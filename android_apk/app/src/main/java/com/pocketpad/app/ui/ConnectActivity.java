package com.pocketpad.app.ui;

import android.app.AlertDialog;
import android.content.Intent;
import android.os.Bundle;
import android.text.InputType;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.appcompat.app.AppCompatActivity;

import com.pocketpad.app.R;
import com.pocketpad.app.net.ControllerClient;
import com.pocketpad.app.net.Protocol;

import java.util.List;

public class ConnectActivity extends AppCompatActivity implements ControllerClient.StateListener {

    private ControllerClient client;
    private LinearLayout discoveredContainer;
    private LinearLayout recentContainer;
    private LinearLayout manualCard;
    private ProgressBar scanProgress;
    private Button btnScanLan;
    private View connectingOverlay;

    private EditText etIp;
    private EditText etUdpPort;
    private EditText etWsPort;
    private EditText etToken;

    private boolean launchedGamepad = false;

    private final ActivityResultLauncher<Intent> qrLauncher = registerForActivityResult(
            new ActivityResultContracts.StartActivityForResult(),
            result -> {
                if (result.getResultCode() == RESULT_OK && result.getData() != null) {
                    String uri = result.getData().getStringExtra(QrScanActivity.EXTRA_PAIRING_URI);
                    if (uri != null) {
                        Protocol.HostInfo host = Protocol.parsePairingUri(uri);
                        if (host != null) {
                            connectToHost(host);
                        } else {
                            Toast.makeText(this, "Invalid PocketPad QR code", Toast.LENGTH_SHORT).show();
                        }
                    }
                }
            }
    );

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_connect);

        client = ControllerClient.getInstance(this);

        discoveredContainer = findViewById(R.id.discovered_container);
        recentContainer = findViewById(R.id.recent_container);
        manualCard = findViewById(R.id.manual_card);
        scanProgress = findViewById(R.id.scan_progress);
        btnScanLan = findViewById(R.id.btn_scan_lan);
        connectingOverlay = findViewById(R.id.connecting_overlay);

        etIp = findViewById(R.id.et_ip);
        etUdpPort = findViewById(R.id.et_udp_port);
        etWsPort = findViewById(R.id.et_ws_port);
        etToken = findViewById(R.id.et_token);

        findViewById(R.id.btn_scan_qr).setOnClickListener(v -> {
            Intent intent = new Intent(this, QrScanActivity.class);
            qrLauncher.launch(intent);
        });

        findViewById(R.id.btn_toggle_manual).setOnClickListener(v -> {
            manualCard.setVisibility(manualCard.getVisibility() == View.VISIBLE ? View.GONE : View.VISIBLE);
        });

        findViewById(R.id.btn_paste_uri).setOnClickListener(v -> showPasteUriDialog());
        findViewById(R.id.btn_connect_manual).setOnClickListener(v -> connectManual());
        btnScanLan.setOnClickListener(v -> client.discoverHosts());
    }

    @Override
    protected void onStart() {
        super.onStart();
        launchedGamepad = false;
        client.addListener(this);
        renderState();
        client.discoverHosts();
    }

    @Override
    protected void onStop() {
        client.removeListener(this);
        super.onStop();
    }

    private void connectToHost(Protocol.HostInfo host) {
        if (host.token == null || host.token.trim().isEmpty()) {
            // Check if this host was previously paired so reconnect stays one-tap.
            for (Protocol.HostInfo recent : client.getRecentHosts()) {
                if (recent.key().equals(host.key()) && recent.token != null && !recent.token.trim().isEmpty()) {
                    launchedGamepad = false;
                    client.connect(new Protocol.HostInfo(
                            host.name, host.ip, host.udpPort, host.wsPort, recent.token, host.version, 0L
                    ));
                    return;
                }
            }
            showEnterTokenDialog(host);
            return;
        }
        launchedGamepad = false;
        client.connect(host);
    }

    private void showEnterTokenDialog(Protocol.HostInfo host) {
        EditText input = new EditText(this);
        input.setHint("8-character token from PC dashboard");
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS);
        int pad = (int) (16 * getResources().getDisplayMetrics().density);
        LinearLayout wrapper = new LinearLayout(this);
        wrapper.setPadding(pad, pad / 2, pad, 0);
        wrapper.addView(input, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
        ));

        new AlertDialog.Builder(this)
                .setTitle("Pair with " + host.name)
                .setMessage("Enter the pairing token shown on " + host.ip + " (or scan the QR code).")
                .setView(wrapper)
                .setPositiveButton("Connect", (d, w) -> {
                    String entered = input.getText().toString().trim();
                    if (entered.isEmpty()) {
                        Toast.makeText(this, "Pairing token is required", Toast.LENGTH_SHORT).show();
                        return;
                    }
                    launchedGamepad = false;
                    client.connect(new Protocol.HostInfo(
                            host.name, host.ip, host.udpPort, host.wsPort, entered, host.version, 0L
                    ));
                })
                .setNegativeButton("Cancel", null)
                .show();
    }

    private void connectManual() {
        String ip = etIp.getText().toString().trim();
        String token = etToken.getText().toString().trim();
        if (ip.isEmpty() || token.isEmpty()) {
            Toast.makeText(this, "Enter Host IP and Pairing Token", Toast.LENGTH_SHORT).show();
            return;
        }
        int udpPort = parsePort(etUdpPort.getText().toString().trim(), Protocol.DEFAULT_UDP_PORT);
        int wsPort = parsePort(etWsPort.getText().toString().trim(), Protocol.DEFAULT_WS_PORT);
        connectToHost(new Protocol.HostInfo(ip, ip, udpPort, wsPort, token, Protocol.VERSION, 0L));
    }

    private int parsePort(String s, int fallback) {
        try {
            int p = Integer.parseInt(s);
            return (p > 0 && p <= 65535) ? p : fallback;
        } catch (NumberFormatException e) {
            return fallback;
        }
    }

    private void showPasteUriDialog() {
        EditText input = new EditText(this);
        input.setHint("pocketpad://192.168.1.42:55551:55552:A7F9C2");
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        int pad = (int) (16 * getResources().getDisplayMetrics().density);
        LinearLayout wrapper = new LinearLayout(this);
        wrapper.setPadding(pad, pad / 2, pad, 0);
        wrapper.addView(input, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
        ));

        new AlertDialog.Builder(this)
                .setTitle("Paste Pairing URI")
                .setView(wrapper)
                .setPositiveButton("Connect", (d, w) -> {
                    Protocol.HostInfo parsed = Protocol.parsePairingUri(input.getText().toString());
                    if (parsed != null) {
                        connectToHost(parsed);
                    } else {
                        Toast.makeText(this, "Expected pocketpad://<ip>:<udpPort>:<wsPort>:<token>", Toast.LENGTH_LONG).show();
                    }
                })
                .setNegativeButton("Cancel", null)
                .show();
    }

    @Override
    public void onStateChanged() {
        renderState();
    }

    private void renderState() {
        ControllerClient.Phase phase = client.getPhase();
        connectingOverlay.setVisibility(phase == ControllerClient.Phase.CONNECTING ? View.VISIBLE : View.GONE);
        scanProgress.setVisibility(client.isScanning() ? View.VISIBLE : View.GONE);
        btnScanLan.setText(client.isScanning() ? "Scanning..." : "Scan LAN");
        btnScanLan.setEnabled(!client.isScanning());

        if (phase == ControllerClient.Phase.CONNECTED && !launchedGamepad) {
            launchedGamepad = true;
            startActivity(new Intent(this, GamepadActivity.class));
            return;
        }

        if (phase == ControllerClient.Phase.ERROR && client.getErrorMessage() != null) {
            Toast.makeText(this, client.getErrorMessage(), Toast.LENGTH_LONG).show();
            client.disconnect(false);
            return;
        }

        renderHostList(discoveredContainer, client.getDiscoveredHosts(), false,
                client.isScanning()
                        ? "Broadcasting POCKETPAD_DISCOVER on UDP :55550..."
                        : "No PC hosts discovered yet. Make sure PocketPad PC Host is running on the same Wi-Fi, or use QR / Manual USB.");

        renderHostList(recentContainer, client.getRecentHosts(), true,
                "Recently paired hosts will appear here for one-tap reconnect.");
    }

    private void renderHostList(LinearLayout container, List<Protocol.HostInfo> hosts, boolean allowDelete, String emptyText) {
        container.removeAllViews();
        if (hosts.isEmpty()) {
            TextView tv = new TextView(this);
            tv.setText(emptyText);
            tv.setTextColor(0xFF94A3B8);
            tv.setTextSize(13f);
            int pad = (int) (14 * getResources().getDisplayMetrics().density);
            tv.setPadding(pad, pad, pad, pad);
            tv.setBackgroundResource(R.drawable.bg_card_subtle);
            container.addView(tv);
            return;
        }

        for (Protocol.HostInfo host : hosts) {
            View row = getLayoutInflater().inflate(R.layout.item_host, container, false);
            TextView tvName = row.findViewById(R.id.tv_host_name);
            TextView tvSub = row.findViewById(R.id.tv_host_sub);
            Button btnRemove = row.findViewById(R.id.btn_remove_host);

            tvName.setText(host.name);
            String tokenLabel = (host.token != null && !host.token.isEmpty())
                    ? (allowDelete ? "Paired" : "Token ready")
                    : "Token / QR required";
            tvSub.setText(host.ip + "  •  UDP " + host.udpPort + " / WS " + host.wsPort + "  •  " + tokenLabel);
            row.setOnClickListener(v -> connectToHost(host));

            if (allowDelete) {
                btnRemove.setVisibility(View.VISIBLE);
                btnRemove.setOnClickListener(v -> client.removeRecentHost(host));
            } else {
                btnRemove.setVisibility(View.GONE);
            }
            container.addView(row);
        }
    }
}
