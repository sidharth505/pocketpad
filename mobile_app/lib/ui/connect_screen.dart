import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../net/controller_client.dart';
import '../net/protocol.dart';
import 'gamepad_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.client});

  final PocketPadControllerClient client;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _ipController = TextEditingController(text: '192.168.1.');
  final _udpPortController = TextEditingController(
    text: PocketPadProtocol.defaultUdpPort.toString(),
  );
  final _wsPortController = TextEditingController(
    text: PocketPadProtocol.defaultWsPort.toString(),
  );
  final _tokenController = TextEditingController();
  bool _showManualForm = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    widget.client.discoverHosts();
  }

  @override
  void dispose() {
    _ipController.dispose();
    _udpPortController.dispose();
    _wsPortController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _connectToHost(PocketPadHost host) async {
    var targetHost = host;
    if (targetHost.token.trim().isEmpty) {
      final cached = widget.client.recentHosts.where(
        (h) => h.key == targetHost.key && h.token.trim().isNotEmpty,
      );
      if (cached.isNotEmpty) {
        targetHost = targetHost.copyWith(token: cached.first.token);
      } else {
        final enteredToken = await _promptForToken(targetHost);
        if (!mounted || enteredToken == null || enteredToken.isEmpty) {
          return;
        }
        targetHost = targetHost.copyWith(token: enteredToken);
      }
    }

    final ok = await widget.client.connect(targetHost);
    if (!mounted) return;
    if (ok) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GamepadScreen(client: widget.client),
        ),
      );
      if (mounted) {
        // Restore portrait/all orientations and rescan when returning.
        await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    } else {
      final err = widget.client.errorMessage ?? 'Could not connect to host.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err),
          backgroundColor: const Color(0xFF991B1B),
        ),
      );
    }
  }

  Future<String?> _promptForToken(PocketPadHost host) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131B2C),
        title: Text('Pair with ${host.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Enter the pairing token shown on ${host.ip} (or scan the QR code).',
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Pairing Token',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _openQrScanner() async {
    final scanned = await Navigator.of(context).push<PocketPadHost>(
      MaterialPageRoute<PocketPadHost>(
        builder: (_) => const QrScannerScreen(),
      ),
    );
    if (scanned != null && mounted) {
      await _connectToHost(scanned);
    }
  }

  Future<void> _connectManual() async {
    final ip = _ipController.text.trim();
    final udpPort = int.tryParse(_udpPortController.text.trim()) ??
        PocketPadProtocol.defaultUdpPort;
    final wsPort = int.tryParse(_wsPortController.text.trim()) ??
        PocketPadProtocol.defaultWsPort;
    final token = _tokenController.text.trim();

    if (ip.isEmpty || token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter both Host IP and Pairing Token.'),
        ),
      );
      return;
    }

    final host = PocketPadHost(
      name: ip,
      ip: ip,
      udpPort: udpPort,
      wsPort: wsPort,
      token: token,
    );
    await _connectToHost(host);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.client,
      builder: (context, _) {
        final client = widget.client;
        final isConnecting = client.phase == ConnectionPhase.connecting;

        return Scaffold(
          backgroundColor: const Color(0xFF0B0F17),
          appBar: AppBar(
            backgroundColor: const Color(0xFF0F1624),
            elevation: 0,
            title: const Row(
              children: <Widget>[
                Icon(Icons.sports_esports_rounded, color: Color(0xFF38BDF8)),
                SizedBox(width: 10),
                Text(
                  'PocketPad',
                  style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.4),
                ),
              ],
            ),
            actions: <Widget>[
              IconButton(
                tooltip: 'Scan LAN',
                onPressed: client.isScanning || isConnecting
                    ? null
                    : () => client.discoverHosts(),
                icon: client.isScanning
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          body: Stack(
            children: <Widget>[
              ListView(
                padding: const EdgeInsets.all(16),
                children: <Widget>[
                  // Primary action buttons: QR Scan & Manual / USB Tethering
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: isConnecting ? null : _openQrScanner,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          label: const Text(
                            'Scan QR Code',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: isConnecting
                              ? null
                              : () {
                                  setState(() {
                                    _showManualForm = !_showManualForm;
                                  });
                                },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFE2E8F0),
                            side: const BorderSide(color: Color(0xFF334155)),
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.usb_rounded),
                          label: const Text(
                            'Manual / USB',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_showManualForm) ...<Widget>[
                    const SizedBox(height: 16),
                    _buildManualConnectCard(isConnecting),
                  ],
                  const SizedBox(height: 22),
                  _buildSectionHeader(
                    title: 'Discovered PCs (LAN)',
                    trailing: TextButton.icon(
                      onPressed: client.isScanning || isConnecting
                          ? null
                          : () => client.discoverHosts(),
                      icon: const Icon(Icons.wifi_find_rounded, size: 18),
                      label: Text(client.isScanning ? 'Scanning...' : 'Scan'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (client.discoveredHosts.isEmpty)
                    _buildEmptyCard(
                      icon: Icons.radar_rounded,
                      text: client.isScanning
                          ? 'Broadcasting POCKETPAD_DISCOVER on UDP :55550...'
                          : 'No PC hosts found on LAN yet. Ensure PocketPad PC Host is running on the same Wi-Fi, or use QR / Manual USB tethering.',
                    )
                  else
                    ...client.discoveredHosts.map(
                      (host) => _buildHostTile(
                        host: host,
                        subtitle:
                            '${host.ip}  •  UDP ${host.udpPort} / WS ${host.wsPort}  •  Token / QR required',
                        onTap: isConnecting ? null : () => _connectToHost(host),
                      ),
                    ),
                  const SizedBox(height: 22),
                  _buildSectionHeader(title: 'Recent Hosts'),
                  const SizedBox(height: 8),
                  if (client.recentHosts.isEmpty)
                    _buildEmptyCard(
                      icon: Icons.history_rounded,
                      text: 'Connected hosts will be saved here for quick reconnect.',
                    )
                  else
                    ...client.recentHosts.map(
                      (host) => _buildHostTile(
                        host: host,
                        subtitle: '${host.ip}:${host.wsPort}  •  Paired',
                        onTap: isConnecting ? null : () => _connectToHost(host),
                        onDelete: () => client.removeRecentHost(host),
                      ),
                    ),
                  const SizedBox(height: 24),
                  _buildUsbHintCard(),
                ],
              ),
              if (isConnecting)
                Container(
                  color: Colors.black.withOpacity(0.6),
                  child: Center(
                    child: Card(
                      color: const Color(0xFF131B2C),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: Color(0xFF334155)),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 28,
                          vertical: 24,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            CircularProgressIndicator(color: Color(0xFF38BDF8)),
                            SizedBox(height: 16),
                            Text(
                              'Pairing with PC Host...',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSectionHeader({required String title, Widget? trailing}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Text(
          title,
          style: const TextStyle(
            color: Color(0xFF94A3B8),
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.7,
          ),
        ),
        if (trailing != null) trailing,
      ],
    );
  }

  Widget _buildEmptyCard({required IconData icon, required String text}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF1E293B)),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, color: const Color(0xFF64748B)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHostTile({
    required PocketPadHost host,
    required String subtitle,
    VoidCallback? onTap,
    VoidCallback? onDelete,
  }) {
    return Card(
      color: const Color(0xFF131B2C),
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF253147)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: const Color(0xFF0EA5E9).withOpacity(0.15),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.computer_rounded, color: Color(0xFF38BDF8)),
        ),
        title: Text(
          host.name,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (onDelete != null)
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                color: const Color(0xFF64748B),
                onPressed: onDelete,
              ),
            const Icon(Icons.chevron_right_rounded, color: Color(0xFF38BDF8)),
          ],
        ),
        onTap: onTap,
      ),
    );
  }

  Widget _buildManualConnectCard(bool isConnecting) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF131B2C),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF253147)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            'Manual / USB Tethering Connect',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ipController,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'PC IP Address',
              hintText: 'e.g. 192.168.1.42 or 192.168.42.129',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _udpPortController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'UDP Port',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _wsPortController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'WS Port',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _tokenController,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Pairing Token',
              hintText: 'Shown on PC Dashboard (e.g. A7F9C2)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: isConnecting ? null : _connectManual,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: const Color(0xFF04130D),
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            child: const Text(
              'Connect',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUsbHintCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1E293B)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.tips_and_updates_outlined,
              size: 18, color: Color(0xFF38BDF8)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Lowest Latency Tip: Enable Android USB Tethering and scan the QR code or enter the PC\'s USB interface IP shown on the host dashboard (http://localhost:55552).',
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fullscreen QR scanner screen parsing `pocketpad://<ip>:<udpPort>:<wsPort>:<token>`.
class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _handled = false;
  bool _torchOn = false;

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) continue;
      final parsed = PairingUri.parse(raw);
      if (parsed != null) {
        _handled = true;
        Navigator.of(context).pop(parsed);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black87,
        title: const Text('Scan PocketPad QR'),
        actions: <Widget>[
          IconButton(
            icon: Icon(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
            ),
            onPressed: () async {
              await _scannerController.toggleTorch();
              if (mounted) {
                setState(() {
                  _torchOn = !_torchOn;
                });
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.cameraswitch_rounded),
            onPressed: () => _scannerController.switchCamera(),
          ),
        ],
      ),
      body: Stack(
        children: <Widget>[
          MobileScanner(
            controller: _scannerController,
            onDetect: _onDetect,
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: const Color(0xFF38BDF8),
                  width: 3,
                ),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 40,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.72),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Point at the QR code on the PocketPad PC Dashboard (http://localhost:55552)',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
