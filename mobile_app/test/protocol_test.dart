import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketpad_mobile/net/protocol.dart';

void main() {
  group('PocketPadButtons bitmask constants', () {
    test('match PROTOCOL.md bit indices 0..15', () {
      expect(PocketPadButtons.a, 0x0001);
      expect(PocketPadButtons.b, 0x0002);
      expect(PocketPadButtons.x, 0x0004);
      expect(PocketPadButtons.y, 0x0008);
      expect(PocketPadButtons.lb, 0x0010);
      expect(PocketPadButtons.rb, 0x0020);
      expect(PocketPadButtons.back, 0x0040);
      expect(PocketPadButtons.start, 0x0080);
      expect(PocketPadButtons.l3, 0x0100);
      expect(PocketPadButtons.r3, 0x0200);
      expect(PocketPadButtons.dUp, 0x0400);
      expect(PocketPadButtons.dDown, 0x0800);
      expect(PocketPadButtons.dLeft, 0x1000);
      expect(PocketPadButtons.dRight, 0x2000);
      expect(PocketPadButtons.guide, 0x4000);
      expect(PocketPadButtons.reserved, 0x8000);
    });

    test('flags match PROTOCOL.md bitmask', () {
      expect(PocketPadFlags.none, 0x00);
      expect(PocketPadFlags.resetAll, 0x01);
      expect(PocketPadFlags.keepalive, 0x02);
    });
  });

  group('PocketPadPacket 20-byte Little-Endian encoding', () {
    test('encodes exact 20 bytes matching struct "<2sIBHhhhhBBB"', () {
      const packet = PocketPadPacket(
        seq: 0x01020304,
        playerId: 1,
        buttons:
            PocketPadButtons.a | PocketPadButtons.x | PocketPadButtons.guide,
        lx: -32768,
        ly: 32767,
        rx: -1200,
        ry: 400,
        lt: 127,
        rt: 255,
        flags: PocketPadFlags.keepalive,
      );

      final bytes = packet.encode();
      expect(bytes.length, 20);
      expect(
        bytes,
        Uint8List.fromList(<int>[
          0x50, 0x50, // "PP"
          0x04, 0x03, 0x02, 0x01, // seq = 0x01020304 (LE)
          0x01, // player_id = 1
          0x05, 0x40, // buttons = 0x4005 (LE)
          0x00, 0x80, // lx = -32768 (LE)
          0xFF, 0x7F, // ly = 32767 (LE)
          0x50, 0xFB, // rx = -1200 (LE)
          0x90, 0x01, // ry = 400 (LE)
          0x7F, // lt = 127
          0xFF, // rt = 255
          0x02, // flags = keepalive (0x02)
        ]),
      );

      final decoded = PocketPadPacket.decode(bytes);
      expect(decoded.seq, 0x01020304);
      expect(decoded.playerId, 1);
      expect(decoded.buttons, 0x4005);
      expect(decoded.lx, -32768);
      expect(decoded.ly, 32767);
      expect(decoded.rx, -1200);
      expect(decoded.ry, 400);
      expect(decoded.lt, 127);
      expect(decoded.rt, 255);
      expect(decoded.flags, PocketPadFlags.keepalive);
    });

    test('supports uint32 max seq and reset_all flag', () {
      const packet = PocketPadPacket(
        seq: 0xFFFFFFFF,
        playerId: 3,
        buttons: 0xFFFF,
        lx: 0,
        ly: 0,
        rx: 0,
        ry: 0,
        lt: 0,
        rt: 0,
        flags: PocketPadFlags.resetAll,
      );

      final bytes = packet.encode();
      expect(bytes.length, 20);
      final decoded = PocketPadPacket.decode(bytes);
      expect(decoded.seq, 0xFFFFFFFF);
      expect(decoded.playerId, 3);
      expect(decoded.buttons, 0xFFFF);
      expect(decoded.flags, PocketPadFlags.resetAll);
    });

    test('decode throws FormatException on wrong length or bad magic', () {
      expect(
        () => PocketPadPacket.decode(Uint8List(19)),
        throwsFormatException,
      );
      final badMagic = PocketPadPacket(seq: 1).encode();
      badMagic[0] = 0x58; // 'X'
      expect(
        () => PocketPadPacket.decode(badMagic),
        throwsFormatException,
      );
    });

    test('axis and trigger normalization clamps and scales accurately', () {
      expect(PocketPadProtocol.normToInt16(-1.5), -32768);
      expect(PocketPadProtocol.normToInt16(-1.0), -32768);
      expect(PocketPadProtocol.normToInt16(0.0), 0);
      expect(PocketPadProtocol.normToInt16(1.0), 32767);
      expect(PocketPadProtocol.normToInt16(1.5), 32767);

      expect(PocketPadProtocol.normToUint8(-0.2), 0);
      expect(PocketPadProtocol.normToUint8(0.0), 0);
      expect(PocketPadProtocol.normToUint8(1.0), 255);
      expect(PocketPadProtocol.normToUint8(1.5), 255);
    });
  });

  group('PairingUri & DiscoveryHost parsing', () {
    test('parses valid pocketpad:// URI', () {
      final host = PairingUri.parse('pocketpad://192.168.1.42:55551:55552:A7F9C2');
      expect(host, isNotNull);
      expect(host!.ip, '192.168.1.42');
      expect(host.udpPort, 55551);
      expect(host.wsPort, 55552);
      expect(host.token, 'A7F9C2');
    });

    test('rejects malformed pairing URIs', () {
      expect(PairingUri.parse('http://192.168.1.42:55551:55552:ABC'), isNull);
      expect(PairingUri.parse('pocketpad://192.168.1.42:55551'), isNull);
      expect(PairingUri.parse('pocketpad://192.168.1.42:99999:55552:ABC'), isNull);
      expect(PairingUri.parse('pocketpad://:55551:55552:ABC'), isNull);
    });

    test('parses UDP discovery JSON response', () {
      const payload = '''
      {
        "app": "PocketPad",
        "name": "DESKTOP-GAMING",
        "ip": "192.168.1.42",
        "udpPort": 55551,
        "wsPort": 55552,
        "token": "A7F9C2",
        "version": 1
      }
      ''';
      final host = PocketPadHost.tryFromDiscoveryPayload(payload);
      expect(host, isNotNull);
      expect(host!.name, 'DESKTOP-GAMING');
      expect(host.ip, '192.168.1.42');
      expect(host.udpPort, 55551);
      expect(host.wsPort, 55552);
      expect(host.token, 'A7F9C2');
      expect(host.version, 1);
    });
  });
}
