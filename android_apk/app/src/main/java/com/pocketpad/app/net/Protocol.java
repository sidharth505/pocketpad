package com.pocketpad.app.net;

import org.json.JSONObject;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * Exact PocketPad v1 binary UDP protocol (<2sIBHhhhhBBB, 20 bytes Little-Endian)
 * and pairing/discovery schemas matching PROTOCOL.md.
 */
public final class Protocol {
    private Protocol() {}

    public static final int VERSION = 1;
    public static final int DISCOVERY_PORT = 55550;
    public static final int DEFAULT_UDP_PORT = 55551;
    public static final int DEFAULT_WS_PORT = 55552;
    public static final String DISCOVER_PAYLOAD = "POCKETPAD_DISCOVER";
    public static final int PACKET_LENGTH = 20;
    public static final byte MAGIC_0 = 'P';
    public static final byte MAGIC_1 = 'P';

    // Button bitmask constants (uint16) matching PROTOCOL.md
    public static final int BTN_A = 1 << 0;       // 0x0001
    public static final int BTN_B = 1 << 1;       // 0x0002
    public static final int BTN_X = 1 << 2;       // 0x0004
    public static final int BTN_Y = 1 << 3;       // 0x0008
    public static final int BTN_LB = 1 << 4;      // 0x0010
    public static final int BTN_RB = 1 << 5;      // 0x0020
    public static final int BTN_BACK = 1 << 6;    // 0x0040
    public static final int BTN_START = 1 << 7;   // 0x0080
    public static final int BTN_L3 = 1 << 8;      // 0x0100
    public static final int BTN_R3 = 1 << 9;      // 0x0200
    public static final int BTN_D_UP = 1 << 10;   // 0x0400
    public static final int BTN_D_DOWN = 1 << 11; // 0x0800
    public static final int BTN_D_LEFT = 1 << 12; // 0x1000
    public static final int BTN_D_RIGHT = 1 << 13;// 0x2000
    public static final int BTN_GUIDE = 1 << 14;  // 0x4000
    public static final int BTN_RESERVED = 1 << 15;// 0x8000

    // Packet flags bitmask (uint8)
    public static final int FLAG_NONE = 0x00;
    public static final int FLAG_RESET_ALL = 0x01;
    public static final int FLAG_KEEPALIVE = 0x02;

    public static short normToInt16(float value) {
        float clamped = Math.max(-1.0f, Math.min(1.0f, value));
        if (clamped >= 0.0f) {
            int scaled = Math.round(clamped * 32767.0f);
            return (short) Math.max(0, Math.min(32767, scaled));
        } else {
            int scaled = Math.round(clamped * 32768.0f);
            return (short) Math.max(-32768, Math.min(0, scaled));
        }
    }

    public static int normToUint8(float value) {
        float clamped = Math.max(0.0f, Math.min(1.0f, value));
        return Math.max(0, Math.min(255, Math.round(clamped * 255.0f)));
    }

    public static byte[] encodePacket(
            long seq,
            int playerId,
            int buttons,
            short lx,
            short ly,
            short rx,
            short ry,
            int lt,
            int rt,
            int flags
    ) {
        byte[] out = new byte[PACKET_LENGTH];
        encodePacketInto(out, seq, playerId, buttons, lx, ly, rx, ry, lt, rt, flags);
        return out;
    }

    /** Zero-allocation encoder writing directly into a 20-byte buffer. */
    public static void encodePacketInto(
            byte[] dst,
            long seq,
            int playerId,
            int buttons,
            short lx,
            short ly,
            short rx,
            short ry,
            int lt,
            int rt,
            int flags
    ) {
        if (dst.length < PACKET_LENGTH) {
            throw new IllegalArgumentException("Buffer must be at least 20 bytes");
        }
        ByteBuffer buf = ByteBuffer.wrap(dst, 0, PACKET_LENGTH).order(ByteOrder.LITTLE_ENDIAN);
        buf.put(MAGIC_0);
        buf.put(MAGIC_1);
        buf.putInt((int) (seq & 0xFFFFFFFFL));
        buf.put((byte) (Math.max(0, Math.min(3, playerId)) & 0xFF));
        buf.putShort((short) (buttons & 0xFFFF));
        buf.putShort(lx);
        buf.putShort(ly);
        buf.putShort(rx);
        buf.putShort(ry);
        buf.put((byte) (Math.max(0, Math.min(255, lt)) & 0xFF));
        buf.put((byte) (Math.max(0, Math.min(255, rt)) & 0xFF));
        buf.put((byte) (flags & 0xFF));
    }

    public static final class DecodedPacket {
        public final long seq;
        public final int playerId;
        public final int buttons;
        public final short lx;
        public final short ly;
        public final short rx;
        public final short ry;
        public final int lt;
        public final int rt;
        public final int flags;

        public DecodedPacket(
                long seq, int playerId, int buttons,
                short lx, short ly, short rx, short ry,
                int lt, int rt, int flags
        ) {
            this.seq = seq;
            this.playerId = playerId;
            this.buttons = buttons;
            this.lx = lx;
            this.ly = ly;
            this.rx = rx;
            this.ry = ry;
            this.lt = lt;
            this.rt = rt;
            this.flags = flags;
        }
    }

    public static DecodedPacket decodePacket(byte[] bytes) {
        if (bytes == null || bytes.length != PACKET_LENGTH) {
            throw new IllegalArgumentException("Expected 20 bytes");
        }
        ByteBuffer buf = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
        byte m0 = buf.get();
        byte m1 = buf.get();
        if (m0 != MAGIC_0 || m1 != MAGIC_1) {
            throw new IllegalArgumentException("Invalid magic header");
        }
        long seq = buf.getInt() & 0xFFFFFFFFL;
        int playerId = buf.get() & 0xFF;
        int buttons = buf.getShort() & 0xFFFF;
        short lx = buf.getShort();
        short ly = buf.getShort();
        short rx = buf.getShort();
        short ry = buf.getShort();
        int lt = buf.get() & 0xFF;
        int rt = buf.get() & 0xFF;
        int flags = buf.get() & 0xFF;
        return new DecodedPacket(seq, playerId, buttons, lx, ly, rx, ry, lt, rt, flags);
    }

    public static final class HostInfo {
        public final String name;
        public final String ip;
        public final int udpPort;
        public final int wsPort;
        public final String token;
        public final int version;
        public final long lastConnectedMs;

        public HostInfo(String name, String ip, int udpPort, int wsPort, String token, int version, long lastConnectedMs) {
            this.name = name;
            this.ip = ip;
            this.udpPort = udpPort;
            this.wsPort = wsPort;
            this.token = token;
            this.version = version;
            this.lastConnectedMs = lastConnectedMs;
        }

        public String key() {
            return ip + ":" + udpPort + ":" + wsPort;
        }

        public HostInfo withLastConnectedMs(long ts) {
            return new HostInfo(name, ip, udpPort, wsPort, token, version, ts);
        }

        public JSONObject toJson() {
            JSONObject obj = new JSONObject();
            try {
                obj.put("name", name);
                obj.put("ip", ip);
                obj.put("udpPort", udpPort);
                obj.put("wsPort", wsPort);
                obj.put("token", token);
                obj.put("version", version);
                obj.put("lastConnectedMs", lastConnectedMs);
            } catch (Exception ignored) {}
            return obj;
        }

        public static HostInfo tryFromDiscoveryJson(String rawJson, String fallbackIp) {
            if (rawJson == null || rawJson.isEmpty()) return null;
            try {
                JSONObject obj = new JSONObject(rawJson);
                if (!"PocketPad".equals(obj.optString("app"))) return null;
                String ip = obj.optString("ip", "").trim();
                if (ip.isEmpty()) ip = fallbackIp != null ? fallbackIp.trim() : "";
                if (ip.isEmpty()) return null;
                String name = obj.optString("name", "").trim();
                if (name.isEmpty()) name = ip;
                int udpPort = obj.optInt("udpPort", DEFAULT_UDP_PORT);
                int wsPort = obj.optInt("wsPort", DEFAULT_WS_PORT);
                String token = obj.optString("token", "").trim();
                int version = obj.optInt("version", VERSION);
                return new HostInfo(name, ip, udpPort, wsPort, token, version, 0L);
            } catch (Exception e) {
                return null;
            }
        }

        public static HostInfo tryFromStoredJson(JSONObject obj) {
            if (obj == null) return null;
            String ip = obj.optString("ip", "").trim();
            if (ip.isEmpty()) return null;
            String name = obj.optString("name", "").trim();
            if (name.isEmpty()) name = ip;
            int udpPort = obj.optInt("udpPort", DEFAULT_UDP_PORT);
            int wsPort = obj.optInt("wsPort", DEFAULT_WS_PORT);
            String token = obj.optString("token", "").trim();
            int version = obj.optInt("version", VERSION);
            long lastConnectedMs = obj.optLong("lastConnectedMs", 0L);
            return new HostInfo(name, ip, udpPort, wsPort, token, version, lastConnectedMs);
        }
    }

    /** Parses `pocketpad://<ip>:<udpPort>:<wsPort>:<token>`. */
    public static HostInfo parsePairingUri(String raw) {
        if (raw == null) return null;
        String trimmed = raw.trim();
        if (trimmed.length() < 12) return null;
        if (!trimmed.regionMatches(true, 0, "pocketpad://", 0, 12)) {
            return null;
        }
        String rest = trimmed.substring(12);
        String[] parts = rest.split(":", -1);
        if (parts.length != 4) return null;
        String ip = parts[0].trim();
        String token = parts[3].trim();
        int udpPort;
        int wsPort;
        try {
            udpPort = Integer.parseInt(parts[1].trim());
            wsPort = Integer.parseInt(parts[2].trim());
        } catch (NumberFormatException e) {
            return null;
        }
        if (ip.isEmpty() || token.isEmpty()
                || udpPort <= 0 || udpPort > 65535
                || wsPort <= 0 || wsPort > 65535) {
            return null;
        }
        return new HostInfo(ip, ip, udpPort, wsPort, token, VERSION, 0L);
    }
}
