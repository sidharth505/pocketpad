package com.pocketpad.app.net;

import org.junit.Test;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;

public class ProtocolTest {

    @Test
    public void bitmasksMatchProtocolSpec() {
        assertEquals(0x0001, Protocol.BTN_A);
        assertEquals(0x0002, Protocol.BTN_B);
        assertEquals(0x0004, Protocol.BTN_X);
        assertEquals(0x0008, Protocol.BTN_Y);
        assertEquals(0x0010, Protocol.BTN_LB);
        assertEquals(0x0020, Protocol.BTN_RB);
        assertEquals(0x0040, Protocol.BTN_BACK);
        assertEquals(0x0080, Protocol.BTN_START);
        assertEquals(0x0100, Protocol.BTN_L3);
        assertEquals(0x0200, Protocol.BTN_R3);
        assertEquals(0x0400, Protocol.BTN_D_UP);
        assertEquals(0x0800, Protocol.BTN_D_DOWN);
        assertEquals(0x1000, Protocol.BTN_D_LEFT);
        assertEquals(0x2000, Protocol.BTN_D_RIGHT);
        assertEquals(0x4000, Protocol.BTN_GUIDE);
        assertEquals(0x8000, Protocol.BTN_RESERVED);
        assertEquals(0x01, Protocol.FLAG_RESET_ALL);
        assertEquals(0x02, Protocol.FLAG_KEEPALIVE);
    }

    @Test
    public void encodesExact20ByteGoldenVector() {
        byte[] actual = Protocol.encodePacket(
                0x01020304L,
                1,
                Protocol.BTN_A | Protocol.BTN_X | Protocol.BTN_GUIDE,
                (short) -32768,
                (short) 32767,
                (short) -1200,
                (short) 400,
                127,
                255,
                Protocol.FLAG_KEEPALIVE
        );

        byte[] expected = new byte[]{
                0x50, 0x50,                         // "PP"
                0x04, 0x03, 0x02, 0x01,             // seq LE
                0x01,                               // player_id
                0x05, 0x40,                         // buttons LE (0x4005)
                0x00, (byte) 0x80,                  // lx = -32768 LE
                (byte) 0xFF, 0x7F,                  // ly = 32767 LE
                0x50, (byte) 0xFB,                  // rx = -1200 LE
                (byte) 0x90, 0x01,                  // ry = 400 LE
                0x7F,                               // lt = 127
                (byte) 0xFF,                        // rt = 255
                0x02                                // flags = keepalive
        };

        assertEquals(20, actual.length);
        assertArrayEquals(expected, actual);

        Protocol.DecodedPacket decoded = Protocol.decodePacket(actual);
        assertEquals(0x01020304L, decoded.seq);
        assertEquals(1, decoded.playerId);
        assertEquals(0x4005, decoded.buttons);
        assertEquals(-32768, decoded.lx);
        assertEquals(32767, decoded.ly);
        assertEquals(-1200, decoded.rx);
        assertEquals(400, decoded.ry);
        assertEquals(127, decoded.lt);
        assertEquals(255, decoded.rt);
        assertEquals(Protocol.FLAG_KEEPALIVE, decoded.flags);
    }

    @Test
    public void handlesUint32WraparoundAndResetFlag() {
        byte[] bytes = Protocol.encodePacket(
                0xFFFFFFFFL, 3, 0xFFFF,
                (short) 0, (short) 0, (short) 0, (short) 0,
                0, 0, Protocol.FLAG_RESET_ALL
        );
        Protocol.DecodedPacket decoded = Protocol.decodePacket(bytes);
        assertEquals(0xFFFFFFFFL, decoded.seq);
        assertEquals(3, decoded.playerId);
        assertEquals(0xFFFF, decoded.buttons);
        assertEquals(Protocol.FLAG_RESET_ALL, decoded.flags);
    }

    @Test
    public void normalizesAxesAndTriggers() {
        assertEquals((short) -32768, Protocol.normToInt16(-1.5f));
        assertEquals((short) -32768, Protocol.normToInt16(-1.0f));
        assertEquals((short) 0, Protocol.normToInt16(0.0f));
        assertEquals((short) 32767, Protocol.normToInt16(1.0f));
        assertEquals((short) 32767, Protocol.normToInt16(1.5f));

        assertEquals(0, Protocol.normToUint8(-0.2f));
        assertEquals(0, Protocol.normToUint8(0.0f));
        assertEquals(255, Protocol.normToUint8(1.0f));
        assertEquals(255, Protocol.normToUint8(1.5f));
    }

    @Test
    public void parsesPairingUri() {
        Protocol.HostInfo host = Protocol.parsePairingUri("pocketpad://192.168.1.42:55551:55552:A7F9C2");
        assertNotNull(host);
        assertEquals("192.168.1.42", host.ip);
        assertEquals(55551, host.udpPort);
        assertEquals(55552, host.wsPort);
        assertEquals("A7F9C2", host.token);

        assertNull(Protocol.parsePairingUri("http://192.168.1.42:55551:55552:ABC"));
        assertNull(Protocol.parsePairingUri("pocketpad://192.168.1.42:99999:55552:ABC"));
        assertNull(Protocol.parsePairingUri("pocketpad://:55551:55552:ABC"));
    }
}
