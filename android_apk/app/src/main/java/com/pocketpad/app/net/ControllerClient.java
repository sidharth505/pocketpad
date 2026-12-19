package com.pocketpad.app.net;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;

import com.pocketpad.app.haptics.HapticsHelper;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InterfaceAddress;
import java.net.NetworkInterface;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.TimeUnit;

import javax.net.SocketFactory;

import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.WebSocket;
import okhttp3.WebSocketListener;

/**
 * Manages PocketPad LAN UDP discovery (:55550), zero-latency dedicated-thread
 * UDP input streaming + 20 Hz keepalive (:55551), and OkHttp WebSocket control (:55552).
 */
public final class ControllerClient {

    public enum Phase {
        DISCONNECTED,
        CONNECTING,
        CONNECTED,
        ERROR
    }

    public interface StateListener {
        void onStateChanged();
    }

    private static final String PREFS_NAME = "pocketpad_prefs_v1";
    private static final String KEY_RECENT_HOSTS = "recent_hosts_v1";
    private static final String KEY_DEADZONE = "deadzone_v1";
    private static final String KEY_HAPTICS = "haptics_v1";
    private static final String KEY_ANALOG_TRIGGERS = "analog_triggers_v1";
    private static final String KEY_DPAD_SWIPE = "dpad_swipe_v1";

    private static final long MIN_ANALOG_INTERVAL_NS = 8_000_000L; // ~125 Hz cap for continuous sweeps
    private static final long KEEPALIVE_INTERVAL_MS = 50L;         // 20 Hz keepalive

    private static volatile ControllerClient instance;

    public static ControllerClient getInstance(Context context) {
        if (instance == null) {
            synchronized (ControllerClient.class) {
                if (instance == null) {
                    instance = new ControllerClient(context.getApplicationContext());
                }
            }
        }
        return instance;
    }

    private final Context appContext;
    private final SharedPreferences prefs;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final CopyOnWriteArrayList<StateListener> listeners = new CopyOnWriteArrayList<>();

    private final OkHttpClient okHttpClient;

    // Observable state
    private volatile Phase phase = Phase.DISCONNECTED;
    private volatile String errorMessage = null;
    private volatile Protocol.HostInfo connectedHost = null;
    private volatile List<Protocol.HostInfo> discoveredHosts = Collections.emptyList();
    private volatile List<Protocol.HostInfo> recentHosts = Collections.emptyList();
    private volatile boolean scanning = false;
    private volatile Double rttMs = null;
    private volatile String activeProfile = "xbox_default";
    private volatile List<String> availableProfiles = java.util.Arrays.asList(
            "xbox_default", "kbm_fps", "kbm_platformer"
    );
    private volatile boolean vigembusAvailable = true;

    // Settings
    private volatile float deadzone = 0.08f;
    private volatile boolean hapticsEnabled = true;
    private volatile boolean triggerAnalogDrag = true;
    private volatile boolean dpadSwipeMode = true;
    private volatile int playerId = 0;

    // Input state + UDP sender thread synchronization
    private final Object stateLock = new Object();
    private int buttons = 0;
    private short lx = 0;
    private short ly = 0;
    private short rx = 0;
    private short ry = 0;
    private int lt = 0;
    private int rt = 0;
    private boolean pendingDirty = false;
    private boolean pendingUrgent = false;
    private boolean udpRunning = false;

    private Thread udpThread = null;
    private DatagramSocket udpSocket = null;
    private InetAddress targetAddress = null;
    private int targetUdpPort = Protocol.DEFAULT_UDP_PORT;
    private long seq = 0L;

    private WebSocket webSocket = null;
    private volatile boolean wsAuthenticated = false;
    private volatile boolean intentionalDisconnect = false;
    private final Runnable pingRunnable = new Runnable() {
        @Override
        public void run() {
            if (phase == Phase.CONNECTED && webSocket != null) {
                sendPing();
                mainHandler.postDelayed(this, 1000L);
            }
        }
    };
    private final Runnable authFallbackRunnable = new Runnable() {
        @Override
        public void run() {
            Protocol.HostInfo host = connectedHost;
            if (!wsAuthenticated && webSocket != null && host != null) {
                try {
                    JSONObject auth = new JSONObject();
                    auth.put("type", "auth");
                    auth.put("role", "phone");
                    auth.put("token", host.token);
                    auth.put("name", getDeviceName());
                    webSocket.send(auth.toString());
                } catch (Exception ignored) {}
            }
        }
    };

    private ControllerClient(Context context) {
        this.appContext = context;
        this.prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        this.okHttpClient = new OkHttpClient.Builder()
                .connectTimeout(5, TimeUnit.SECONDS)
                .readTimeout(0, TimeUnit.MILLISECONDS)
                .pingInterval(15, TimeUnit.SECONDS)
                .socketFactory(new TcpNoDelaySocketFactory())
                .build();
        loadPrefs();
    }

    private static final class TcpNoDelaySocketFactory extends SocketFactory {
        private final SocketFactory delegate = SocketFactory.getDefault();

        private static Socket configure(Socket s) throws IOException {
            s.setTcpNoDelay(true);
            return s;
        }

        @Override
        public Socket createSocket() throws IOException {
            return configure(delegate.createSocket());
        }

        @Override
        public Socket createSocket(String host, int port) throws IOException {
            return configure(delegate.createSocket(host, port));
        }

        @Override
        public Socket createSocket(String host, int port, InetAddress localHost, int localPort) throws IOException {
            return configure(delegate.createSocket(host, port, localHost, localPort));
        }

        @Override
        public Socket createSocket(InetAddress host, int port) throws IOException {
            return configure(delegate.createSocket(host, port));
        }

        @Override
        public Socket createSocket(InetAddress address, int port, InetAddress localAddress, int localPort) throws IOException {
            return configure(delegate.createSocket(address, port, localAddress, localPort));
        }
    }

    public void addListener(StateListener listener) {
        listeners.addIfAbsent(listener);
    }

    public void removeListener(StateListener listener) {
        listeners.remove(listener);
    }

    private void notifyChanged() {
        mainHandler.post(() -> {
            for (StateListener l : listeners) {
                l.onStateChanged();
            }
        });
    }

    public Phase getPhase() { return phase; }
    public String getErrorMessage() { return errorMessage; }
    public Protocol.HostInfo getConnectedHost() { return connectedHost; }
    public List<Protocol.HostInfo> getDiscoveredHosts() { return discoveredHosts; }
    public List<Protocol.HostInfo> getRecentHosts() { return recentHosts; }
    public boolean isScanning() { return scanning; }
    public Double getRttMs() { return rttMs; }
    public String getActiveProfile() { return activeProfile; }
    public List<String> getAvailableProfiles() { return availableProfiles; }
    public boolean isVigembusAvailable() { return vigembusAvailable; }
    public float getDeadzone() { return deadzone; }
    public boolean isHapticsEnabled() { return hapticsEnabled; }
    public boolean isTriggerAnalogDrag() { return triggerAnalogDrag; }
    public boolean isDpadSwipeMode() { return dpadSwipeMode; }
    public int getPlayerId() { return playerId; }

    private void loadPrefs() {
        deadzone = Math.max(0.0f, Math.min(0.35f, prefs.getFloat(KEY_DEADZONE, 0.08f)));
        hapticsEnabled = prefs.getBoolean(KEY_HAPTICS, true);
        triggerAnalogDrag = prefs.getBoolean(KEY_ANALOG_TRIGGERS, true);
        dpadSwipeMode = prefs.getBoolean(KEY_DPAD_SWIPE, true);

        String rawRecent = prefs.getString(KEY_RECENT_HOSTS, "");
        if (rawRecent != null && !rawRecent.isEmpty()) {
            try {
                JSONArray arr = new JSONArray(rawRecent);
                List<Protocol.HostInfo> loaded = new ArrayList<>();
                for (int i = 0; i < arr.length(); i++) {
                    Protocol.HostInfo info = Protocol.HostInfo.tryFromStoredJson(arr.optJSONObject(i));
                    if (info != null) loaded.add(info);
                }
                Collections.sort(loaded, (a, b) -> Long.compare(b.lastConnectedMs, a.lastConnectedMs));
                recentHosts = Collections.unmodifiableList(loaded);
            } catch (Exception ignored) {}
        }
    }

    public void updateSettings(float newDeadzone, boolean newHaptics, boolean newAnalogTriggers, boolean newDpadSwipe) {
        deadzone = Math.max(0.0f, Math.min(0.35f, newDeadzone));
        hapticsEnabled = newHaptics;
        triggerAnalogDrag = newAnalogTriggers;
        dpadSwipeMode = newDpadSwipe;

        prefs.edit()
                .putFloat(KEY_DEADZONE, deadzone)
                .putBoolean(KEY_HAPTICS, hapticsEnabled)
                .putBoolean(KEY_ANALOG_TRIGGERS, triggerAnalogDrag)
                .putBoolean(KEY_DPAD_SWIPE, dpadSwipeMode)
                .apply();
        notifyChanged();
    }

    private void saveRecentHost(Protocol.HostInfo host) {
        Protocol.HostInfo updated = host.withLastConnectedMs(System.currentTimeMillis());
        List<Protocol.HostInfo> next = new ArrayList<>();
        next.add(updated);
        for (Protocol.HostInfo item : recentHosts) {
            if (!item.key().equals(updated.key())) {
                next.add(item);
            }
            if (next.size() >= 8) break;
        }
        recentHosts = Collections.unmodifiableList(next);
        JSONArray arr = new JSONArray();
        for (Protocol.HostInfo item : next) {
            arr.put(item.toJson());
        }
        prefs.edit().putString(KEY_RECENT_HOSTS, arr.toString()).apply();
        notifyChanged();
    }

    public void removeRecentHost(Protocol.HostInfo host) {
        List<Protocol.HostInfo> next = new ArrayList<>();
        for (Protocol.HostInfo item : recentHosts) {
            if (!item.key().equals(host.key())) {
                next.add(item);
            }
        }
        recentHosts = Collections.unmodifiableList(next);
        JSONArray arr = new JSONArray();
        for (Protocol.HostInfo item : next) {
            arr.put(item.toJson());
        }
        prefs.edit().putString(KEY_RECENT_HOSTS, arr.toString()).apply();
        notifyChanged();
    }

    public void discoverHosts() {
        if (scanning) return;
        scanning = true;
        notifyChanged();

        new Thread(() -> {
            Map<String, Protocol.HostInfo> found = new LinkedHashMap<>();
            DatagramSocket sock = null;
            WifiManager.MulticastLock lock = null;
            try {
                WifiManager wm = (WifiManager) appContext.getSystemService(Context.WIFI_SERVICE);
                if (wm != null) {
                    lock = wm.createMulticastLock("PocketPadDiscover");
                    lock.setReferenceCounted(false);
                    lock.acquire();
                }

                sock = new DatagramSocket();
                sock.setBroadcast(true);
                sock.setSoTimeout(300);

                byte[] payload = Protocol.DISCOVER_PAYLOAD.getBytes(StandardCharsets.UTF_8);
                List<InetAddress> targets = collectBroadcastTargets();

                long deadline = System.currentTimeMillis() + 1600L;
                long nextProbeAt = 0L;

                byte[] recvBuf = new byte[2048];
                while (System.currentTimeMillis() < deadline) {
                    long now = System.currentTimeMillis();
                    if (now >= nextProbeAt) {
                        for (InetAddress target : targets) {
                            try {
                                sock.send(new DatagramPacket(payload, payload.length, target, Protocol.DISCOVERY_PORT));
                            } catch (Exception ignored) {}
                        }
                        nextProbeAt = now + 480L;
                    }

                    try {
                        DatagramPacket dg = new DatagramPacket(recvBuf, recvBuf.length);
                        sock.receive(dg);
                        String json = new String(dg.getData(), dg.getOffset(), dg.getLength(), StandardCharsets.UTF_8);
                        String fallbackIp = dg.getAddress() != null ? dg.getAddress().getHostAddress() : null;
                        Protocol.HostInfo host = Protocol.HostInfo.tryFromDiscoveryJson(json, fallbackIp);
                        if (host != null) {
                            found.put(host.key(), host);
                            discoveredHosts = Collections.unmodifiableList(new ArrayList<>(found.values()));
                            notifyChanged();
                        }
                    } catch (SocketTimeoutException ignored) {
                    }
                }
            } catch (Exception ignored) {
            } finally {
                if (sock != null) {
                    try { sock.close(); } catch (Exception ignored) {}
                }
                if (lock != null && lock.isHeld()) {
                    try { lock.release(); } catch (Exception ignored) {}
                }
                discoveredHosts = Collections.unmodifiableList(new ArrayList<>(found.values()));
                scanning = false;
                notifyChanged();
            }
        }, "PocketPad-Discover").start();
    }

    private List<InetAddress> collectBroadcastTargets() {
        Set<InetAddress> targets = new LinkedHashSet<>();
        try {
            targets.add(InetAddress.getByName("255.255.255.255"));
        } catch (Exception ignored) {}

        try {
            Enumeration<NetworkInterface> ifaces = NetworkInterface.getNetworkInterfaces();
            while (ifaces != null && ifaces.hasMoreElements()) {
                NetworkInterface iface = ifaces.nextElement();
                if (!iface.isUp() || iface.isLoopback()) continue;
                for (InterfaceAddress ia : iface.getInterfaceAddresses()) {
                    InetAddress addr = ia.getAddress();
                    if (!(addr instanceof Inet4Address)) continue;
                    if (ia.getBroadcast() != null) {
                        targets.add(ia.getBroadcast());
                    }
                    byte[] raw = addr.getAddress();
                    if (raw.length == 4) {
                        raw[3] = (byte) 255;
                        targets.add(InetAddress.getByAddress(raw));
                    }
                }
            }
        } catch (Exception ignored) {}

        return new ArrayList<>(targets);
    }

    public void connect(Protocol.HostInfo host) {
        disconnect(false);

        intentionalDisconnect = false;
        phase = Phase.CONNECTING;
        errorMessage = null;
        connectedHost = host;
        rttMs = null;
        wsAuthenticated = false;
        resetLocalInputState();
        notifyChanged();

        new Thread(() -> {
            try {
                InetAddress resolved = resolveIpv4(host.ip);
                DatagramSocket dSock = new DatagramSocket();
                dSock.setTrafficClass(0x10); // IPTOS_LOWDELAY

                synchronized (stateLock) {
                    targetAddress = resolved;
                    targetUdpPort = host.udpPort;
                    udpSocket = dSock;
                    seq = 0L;
                }

                String url = "ws://" + host.ip + ":" + host.wsPort + "/ws"
                        + "?role=phone"
                        + "&token=" + URLEncoder.encode(host.token, "UTF-8")
                        + "&name=" + URLEncoder.encode(getDeviceName(), "UTF-8");

                Request req = new Request.Builder().url(url).build();
                webSocket = okHttpClient.newWebSocket(req, new WebSocketListener() {
                    @Override
                    public void onOpen(WebSocket ws, Response response) {
                        mainHandler.postDelayed(authFallbackRunnable, 250L);
                    }

                    @Override
                    public void onMessage(WebSocket ws, String text) {
                        handleWsMessage(host, text);
                    }

                    @Override
                    public void onClosing(WebSocket ws, int code, String reason) {
                        ws.close(1000, null);
                    }

                    @Override
                    public void onClosed(WebSocket ws, int code, String reason) {
                        if (!intentionalDisconnect) {
                            handleConnectionLost(code == 4001 ? "Pairing rejected (invalid token)" : "Host disconnected");
                        }
                    }

                    @Override
                    public void onFailure(WebSocket ws, Throwable t, Response response) {
                        if (!intentionalDisconnect) {
                            handleConnectionLost("Connection failed: " + (t.getMessage() != null ? t.getMessage() : t.getClass().getSimpleName()));
                        }
                    }
                });
            } catch (Exception e) {
                handleConnectionLost("Connection error: " + e.getMessage());
            }
        }, "PocketPad-Connect").start();
    }

    private InetAddress resolveIpv4(String hostOrIp) throws IOException {
        InetAddress[] all = InetAddress.getAllByName(hostOrIp);
        for (InetAddress addr : all) {
            if (addr instanceof Inet4Address) {
                return addr;
            }
        }
        if (all.length > 0) return all[0];
        throw new IOException("Cannot resolve host: " + hostOrIp);
    }

    private void handleWsMessage(Protocol.HostInfo host, String raw) {
        try {
            JSONObject msg = new JSONObject(raw);
            String type = msg.optString("type", "");
            switch (type) {
                case "auth_ok":
                    wsAuthenticated = true;
                    mainHandler.removeCallbacks(authFallbackRunnable);
                    activeProfile = msg.optString("active_profile", activeProfile);
                    JSONArray profArr = msg.optJSONArray("profiles");
                    if (profArr != null && profArr.length() > 0) {
                        List<String> list = new ArrayList<>();
                        for (int i = 0; i < profArr.length(); i++) {
                            String p = profArr.optString(i, "").trim();
                            if (!p.isEmpty()) list.add(p);
                        }
                        if (!list.isEmpty()) {
                            availableProfiles = Collections.unmodifiableList(list);
                        }
                    }
                    vigembusAvailable = msg.optBoolean("vigembus_available", true);
                    phase = Phase.CONNECTED;
                    errorMessage = null;
                    startUdpSenderThread();
                    mainHandler.removeCallbacks(pingRunnable);
                    mainHandler.post(pingRunnable);
                    saveRecentHost(host);
                    notifyChanged();
                    break;

                case "auth_error":
                    String err = msg.optString("error", "invalid_token");
                    handleConnectionLost("Pairing rejected (" + err + ")");
                    break;

                case "pong":
                    if (msg.has("ts")) {
                        long sentTs = msg.optLong("ts", 0L);
                        long now = System.currentTimeMillis();
                        double measured = Math.max(0.0, Math.min(9999.0, (double) (now - sentTs)));
                        rttMs = measured;
                        if (webSocket != null) {
                            JSONObject rttObj = new JSONObject();
                            rttObj.put("type", "rtt");
                            rttObj.put("rtt_ms", Math.round(measured * 10.0) / 10.0);
                            webSocket.send(rttObj.toString());
                        }
                        notifyChanged();
                    }
                    break;

                case "profile_changed":
                    String next = msg.optString("active_profile", "").trim();
                    if (!next.isEmpty()) {
                        activeProfile = next;
                        notifyChanged();
                    }
                    break;

                case "rumble":
                    if (hapticsEnabled) {
                        int large = msg.optInt("large", 0);
                        int small = msg.optInt("small", 0);
                        HapticsHelper.rumble(appContext, large, small);
                    }
                    break;
            }
        } catch (Exception ignored) {}
    }

    private void startUdpSenderThread() {
        synchronized (stateLock) {
            if (udpRunning) return;
            udpRunning = true;
            pendingDirty = true;
            pendingUrgent = true;
        }

        udpThread = new Thread(() -> {
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_DISPLAY);
            } catch (Throwable ignored) {}

            byte[] packetBuf = new byte[Protocol.PACKET_LENGTH];
            long lastSendNs = 0L;

            while (true) {
                int snapButtons;
                short snapLx, snapLy, snapRx, snapRy;
                int snapLt, snapRt, snapPlayerId;
                int flagsToSend;
                DatagramSocket sock;
                InetAddress addr;
                int port;

                synchronized (stateLock) {
                    while (udpRunning) {
                        long nowNs = System.nanoTime();
                        long elapsedNs = nowNs - lastSendNs;

                        if (pendingDirty) {
                            if (pendingUrgent || lastSendNs == 0L || elapsedNs >= MIN_ANALOG_INTERVAL_NS) {
                                break;
                            }
                            long waitNs = MIN_ANALOG_INTERVAL_NS - elapsedNs;
                            long waitMs = waitNs / 1_000_000L;
                            int remNs = (int) (waitNs % 1_000_000L);
                            try {
                                stateLock.wait(waitMs, remNs);
                            } catch (InterruptedException ignored) {}
                        } else {
                            long elapsedMs = elapsedNs / 1_000_000L;
                            if (lastSendNs == 0L || elapsedMs >= KEEPALIVE_INTERVAL_MS) {
                                break;
                            }
                            long waitMs = KEEPALIVE_INTERVAL_MS - elapsedMs;
                            try {
                                stateLock.wait(waitMs);
                            } catch (InterruptedException ignored) {}
                        }
                    }

                    if (!udpRunning) break;

                    flagsToSend = pendingDirty ? Protocol.FLAG_NONE : Protocol.FLAG_KEEPALIVE;
                    pendingDirty = false;
                    pendingUrgent = false;

                    snapButtons = buttons;
                    snapLx = lx;
                    snapLy = ly;
                    snapRx = rx;
                    snapRy = ry;
                    snapLt = lt;
                    snapRt = rt;
                    snapPlayerId = playerId;

                    sock = udpSocket;
                    addr = targetAddress;
                    port = targetUdpPort;
                    seq = (seq + 1L) & 0xFFFFFFFFL;
                }

                if (sock != null && addr != null && !sock.isClosed()) {
                    Protocol.encodePacketInto(
                            packetBuf,
                            seq,
                            snapPlayerId,
                            snapButtons,
                            snapLx,
                            snapLy,
                            snapRx,
                            snapRy,
                            snapLt,
                            snapRt,
                            flagsToSend
                    );
                    try {
                        sock.send(new DatagramPacket(packetBuf, Protocol.PACKET_LENGTH, addr, port));
                        lastSendNs = System.nanoTime();
                    } catch (Exception ignored) {}
                }
            }
        }, "PocketPad-UDP");
        udpThread.start();
    }

    public void setPlayerId(int id) {
        synchronized (stateLock) {
            playerId = Math.max(0, Math.min(3, id));
            pendingDirty = true;
            pendingUrgent = true;
            stateLock.notifyAll();
        }
        notifyChanged();
    }

    public void setProfile(String profileName) {
        if (phase != Phase.CONNECTED || webSocket == null) return;
        try {
            JSONObject obj = new JSONObject();
            obj.put("type", "set_profile");
            obj.put("profile", profileName);
            webSocket.send(obj.toString());
        } catch (Exception ignored) {}
    }

    private void sendPing() {
        if (webSocket == null) return;
        try {
            JSONObject obj = new JSONObject();
            obj.put("type", "ping");
            obj.put("ts", System.currentTimeMillis());
            webSocket.send(obj.toString());
        } catch (Exception ignored) {}
    }

    public void updateAllInputs(
            int newButtons,
            float normLx, float normLy,
            float normRx, float normRy,
            float normLt, float normRt
    ) {
        short sLx = Protocol.normToInt16(normLx);
        short sLy = Protocol.normToInt16(normLy);
        short sRx = Protocol.normToInt16(normRx);
        short sRy = Protocol.normToInt16(normRy);
        int uLt = Protocol.normToUint8(normLt);
        int uRt = Protocol.normToUint8(normRt);

        synchronized (stateLock) {
            boolean buttonsChanged = newButtons != buttons;
            boolean stickReleased = (sLx == 0 && sLy == 0 && (lx != 0 || ly != 0))
                    || (sRx == 0 && sRy == 0 && (rx != 0 || ry != 0));
            boolean triggerReleased = (uLt == 0 && lt != 0) || (uRt == 0 && rt != 0);
            boolean anyChanged = buttonsChanged
                    || sLx != lx || sLy != ly
                    || sRx != rx || sRy != ry
                    || uLt != lt || uRt != rt;

            if (!anyChanged) return;

            buttons = newButtons;
            lx = sLx;
            ly = sLy;
            rx = sRx;
            ry = sRy;
            lt = uLt;
            rt = uRt;
            pendingDirty = true;
            if (buttonsChanged || stickReleased || triggerReleased) {
                pendingUrgent = true;
            }
            stateLock.notifyAll();
        }
    }

    public void sendResetAll() {
        DatagramSocket sock;
        InetAddress addr;
        int port;
        long resetSeq1;
        long resetSeq2;
        int pid;

        synchronized (stateLock) {
            buttons = 0;
            lx = 0;
            ly = 0;
            rx = 0;
            ry = 0;
            lt = 0;
            rt = 0;
            pendingDirty = false;
            pendingUrgent = false;

            sock = udpSocket;
            addr = targetAddress;
            port = targetUdpPort;
            pid = playerId;
            seq = (seq + 1L) & 0xFFFFFFFFL;
            resetSeq1 = seq;
            seq = (seq + 1L) & 0xFFFFFFFFL;
            resetSeq2 = seq;
        }

        if (sock != null && addr != null && !sock.isClosed()) {
            new Thread(() -> {
                try {
                    byte[] p1 = Protocol.encodePacket(resetSeq1, pid, 0, (short) 0, (short) 0, (short) 0, (short) 0, 0, 0, Protocol.FLAG_RESET_ALL);
                    byte[] p2 = Protocol.encodePacket(resetSeq2, pid, 0, (short) 0, (short) 0, (short) 0, (short) 0, 0, 0, Protocol.FLAG_RESET_ALL);
                    sock.send(new DatagramPacket(p1, p1.length, addr, port));
                    sock.send(new DatagramPacket(p2, p2.length, addr, port));
                } catch (Exception ignored) {}
            }, "PocketPad-Reset").start();
        }
        HapticsHelper.cancel(appContext);
    }

    private void resetLocalInputState() {
        synchronized (stateLock) {
            buttons = 0;
            lx = 0;
            ly = 0;
            rx = 0;
            ry = 0;
            lt = 0;
            rt = 0;
            pendingDirty = false;
            pendingUrgent = false;
        }
    }

    private void handleConnectionLost(String reason) {
        cleanupTransport(true);
        phase = Phase.ERROR;
        errorMessage = reason;
        notifyChanged();
    }

    public void disconnect(boolean sendReset) {
        intentionalDisconnect = true;
        cleanupTransport(sendReset);
        phase = Phase.DISCONNECTED;
        errorMessage = null;
        connectedHost = null;
        rttMs = null;
        notifyChanged();
    }

    private void cleanupTransport(boolean sendReset) {
        mainHandler.removeCallbacks(pingRunnable);
        mainHandler.removeCallbacks(authFallbackRunnable);

        synchronized (stateLock) {
            udpRunning = false;
            stateLock.notifyAll();
        }

        final DatagramSocket oldSock;
        final InetAddress oldAddr;
        final int oldPort;
        final int oldPid;
        final long rSeq1;
        final long rSeq2;

        synchronized (stateLock) {
            oldSock = udpSocket;
            oldAddr = targetAddress;
            oldPort = targetUdpPort;
            oldPid = playerId;
            buttons = 0;
            lx = 0;
            ly = 0;
            rx = 0;
            ry = 0;
            lt = 0;
            rt = 0;
            pendingDirty = false;
            pendingUrgent = false;
            seq = (seq + 1L) & 0xFFFFFFFFL;
            rSeq1 = seq;
            seq = (seq + 1L) & 0xFFFFFFFFL;
            rSeq2 = seq;
            udpSocket = null;
            targetAddress = null;
        }
        if (oldSock != null) {
            new Thread(() -> {
                if (sendReset && oldAddr != null && !oldSock.isClosed()) {
                    try {
                        byte[] p1 = Protocol.encodePacket(rSeq1, oldPid, 0, (short) 0, (short) 0, (short) 0, (short) 0, 0, 0, Protocol.FLAG_RESET_ALL);
                        byte[] p2 = Protocol.encodePacket(rSeq2, oldPid, 0, (short) 0, (short) 0, (short) 0, (short) 0, 0, 0, Protocol.FLAG_RESET_ALL);
                        oldSock.send(new DatagramPacket(p1, p1.length, oldAddr, oldPort));
                        oldSock.send(new DatagramPacket(p2, p2.length, oldAddr, oldPort));
                    } catch (Exception ignored) {}
                }
                try { oldSock.close(); } catch (Exception ignored) {}
            }, "PocketPad-SockClose").start();
        }

        WebSocket ws = webSocket;
        webSocket = null;
        wsAuthenticated = false;
        if (ws != null) {
            try { ws.close(1000, "disconnect"); } catch (Exception ignored) {}
        }
        HapticsHelper.cancel(appContext);
    }

    private String getDeviceName() {
        String manufacturer = Build.MANUFACTURER != null ? Build.MANUFACTURER.trim() : "";
        String model = Build.MODEL != null ? Build.MODEL.trim() : "Android";
        if (!manufacturer.isEmpty() && !model.toLowerCase().startsWith(manufacturer.toLowerCase())) {
            return manufacturer + " " + model;
        }
        return model;
    }
}
