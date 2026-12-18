"""Run on macOS with python3 Tests/verify.py. No vehicle or external network needed."""
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
SCENARIOS = ("healthy", "locked", "changed", "cancel", "refused", "dropped", "stuck",
             "wrongID", "wrongSource", "short", "limit", "limitClear", "ackOnly",
             "padAlready", "padActive", "padManual", "padWrongID", "padWrongDID", "padDriving",
             "padCranking", "padChanging", "padRefused", "padNotConfirmed", "padNoState",
             "padCancel", "padLost", "padDrop", "padMalformed", "padAlreadyKL15", "padUnsupported",
             "lampFull", "lampG28", "lampMixed", "lampReadOnly", "lampBlocked", "lampZero", "lampPadInactive", "lampSelectorDenied", "lampBadSelectorAck",
             "lampSecondDenied", "lampShort", "lampUnsupported", "lampWrongID", "lampWrongDID",
             "lampWrongSource", "lampInterrupted", "lampPending", "lampPendingLimit",
             "batteryRecord", "batterySeparate", "batteryNoHistory", "batteryNoData", "batteryInvalid",
             "batteryMalformed", "batteryWrongSource", "batteryWrongDID", "batteryLow", "batteryLowIBS",
             "batteryCancel", "batterySensor", "batteryNoSOC", "batteryInterrupted", "batteryOneChange",
             "batteryNoCapacity", "batteryBadQuality", "batteryNoHealth", "batteryMissingQuality",
             "batteryPartialSensor", "batteryMalformedHealth", "batteryZeroQuality",
             "batteryStorage", "batteryLowTerminal", "batteryPartialStorage", "batteryRawIBS")


def receive(sock, count):
    data = b""
    while len(data) < count:
        part = sock.recv(count - len(data))
        if not part:
            raise RuntimeError("unexpected disconnect")
        data += part
    return data


def simulate(sock, doip, case):
    def frame(kind, data):
        if doip:
            return struct.pack("!BBHI", 3, 252, kind, len(data)) + data
        return struct.pack("!IH", len(data), kind) + data

    def expect(message):
        actual = receive(sock, len(message))
        assert actual == message, (case, message.hex(), actual.hex())

    if doip:
        expect(bytes.fromhex("03 FC 00 05 00 00 00 0B 0E F3 00 00 00 00 00 00 00 00 00"))
        sock.sendall(frame(6, bytes.fromhex("0E F3 00 10 10 00 00 00 00 00 00 00 00")))
    dst = bytes.fromhex("0E F3 00 40" if doip else "F4 40")
    src = bytes.fromhex("00 40 0E F3" if doip else "40 F4")
    kind = 0x8001 if doip else 1
    ack = frame(0x8002, src + b"\0") if doip else frame(2, dst)

    def query(command, reply, split=False):
        expect(frame(kind, dst + bytes.fromhex(command)))
        prefix = dst if case == "wrongSource" else src
        answer = ack + frame(kind, prefix + reply)
        if split:
            sock.sendall(answer[:3])
            time.sleep(0.01)
            sock.sendall(answer[3:])
        else:
            sock.sendall(answer)

    if case.startswith("lamp"):
        # One BDC-only transaction. Match every address, service, DID and argument,
        # including the absence of writes in unassigned mode and after rejection.
        query("22 F1 50", bytes.fromhex("62 F1 50 0F 20 50" if case == "lampWrongID"
                                       else "62 F1 50 0F 26 80"), split=True)
        if case == "lampWrongID":
            return
        state = bytearray.fromhex("62 E3 B6") + bytearray(65)
        state[10], state[11] = (0, 1) if case == "lampReadOnly" else (1, 0)
        state[-8:] = b"\xfd" * 8
        query("22 E3 B6", state)
        counts = bytearray(106)
        struct.pack_into("!HH", counts, 6 * 2, 0x0102, 0x0304)
        cycles = bytearray(53)
        cycles[6:8] = bytes([7, 13])
        if case in ("lampG28", "lampMixed"):
            counts = bytearray(b"\xc3\x50" * 57)
            counts[:6] = bytes.fromhex("FF FF 13 88 13 88")
            counts[14:16] = b"\0\0"
            if case == "lampG28":
                cycles = bytearray(57)
        if case == "lampWrongSource":
            expect(frame(kind, dst + bytes.fromhex("22 45 14")))
            other = bytes.fromhex("00 12 0E F3" if doip else "12 F4")
            sock.sendall(ack + frame(kind, other + bytes.fromhex("62 45 14") + counts))
            return
        if case == "lampPendingLimit":
            expect(frame(kind, dst + bytes.fromhex("22 45 14")))
            sock.sendall(ack + frame(kind, src + bytes.fromhex("7F 22 78")) * 4)
            return
        if case == "lampShort":
            # Both target slots still fit. A partial array must not be indexed.
            counts, cycles = counts[:-2], cycles[:-1]
        unsupported = bytes.fromhex("7F 22 31")
        query("22 45 14", unsupported if case == "lampUnsupported" else bytes.fromhex("62 45 14") + counts)
        if case == "lampWrongDID":
            query("22 45 16", bytes.fromhex("62 45 15") + cycles)
            return
        query("22 45 16", unsupported if case == "lampUnsupported" else bytes.fromhex("62 45 16") + cycles)
        dtc = bytes.fromhex("59 02 FF")
        if case != "lampReadOnly":
            dtc += bytes.fromhex("80 41 9A 08 80 41 A5 0C")
        if case == "lampG28":
            dtc = bytes.fromhex("59 02 4F 80 41 9A 0F 80 41 A5 0F")
        query("19 02 0C", dtc)

        def detail(ma, forced):
            payload = bytearray(20)
            payload[1], payload[3], payload[10] = 2, forced, 3
            struct.pack_into("!H", payload, 11, ma)
            return bytes.fromhex("62 45 32") + payload

        if case in ("lampReadOnly", "lampBlocked", "lampPadInactive"):
            if case == "lampPadInactive":
                query("22 25 31", bytes.fromhex("62 25 31 05"))
            # Valid unassigned data cannot be attributed to left or right.
            query("22 45 32", detail(999, 1))
            return
        for channel, ma, forced in (("07", 1070, 1), ("08", 2580, 0)):
            query("22 25 31", bytes.fromhex("62 25 31 07"))
            selector = "2E 45 32 " + channel
            if case in ("lampSelectorDenied", "lampG28", "lampMixed") or (case == "lampSecondDenied" and channel == "08"):
                query(selector, bytes.fromhex("7F 2E 22"))
                return
            if case == "lampBadSelectorAck":
                query(selector, bytes.fromhex("6E 45 33"))
                return
            if case == "lampPending" and channel == "07":
                expect(frame(kind, dst + bytes.fromhex(selector)))
                pending = frame(kind, src + bytes.fromhex("7F 2E 78"))
                sock.sendall(ack + pending * 3 + frame(7 if doip else 0x12, b""))
                expect(frame(8 if doip else 0x13, bytes.fromhex("0E F3" if doip else "00 F4")))
                sock.sendall(frame(kind, src + bytes.fromhex("6E 45 32")))
            else:
                query(selector, bytes.fromhex("6E 45 32"))
            if case == "lampZero":
                query("22 45 32", bytes.fromhex("62 45 32") + bytes(20))
                return
            if case == "lampInterrupted" and channel == "08":
                expect(frame(kind, dst + bytes.fromhex("22 45 32")))
                sock.sendall(ack + frame(kind, src + detail(ma, forced))[:-3])
                sock.shutdown(socket.SHUT_WR)
                return
            query("22 45 32", detail(ma, forced))
        return

    if case.startswith("battery"):
        # The only BDC message allowed is the initial vehicle identity check.
        # Match every subsequent frame byte for byte against a DME read, then expect EOF.
        query("22 F1 50", bytes.fromhex("62 F1 50 0F 26 80"))
        bdc = src
        dst = bytes.fromhex("0E F3 00 12" if doip else "F4 12")
        src = bytes.fromhex("00 12 0E F3" if doip else "12 F4")
        ack = frame(0x8002, src + b"\0") if doip else frame(2, dst)
        unsupported = bytes.fromhex("7F 22 31")

        def voltage(mv):
            return bytes.fromhex("41 42") + struct.pack("!H", mv)

        if case == "batteryWrongSource":
            expect(frame(kind, dst + bytes.fromhex("01 42")))
            sock.sendall(ack + frame(kind, bdc + voltage(12700)))
            return
        if case == "batteryNoData":
            query("01 42", bytes.fromhex("7F 01 12"))
            for did in ("58 53", "40 B5", "59 AA", "40 AD", "40 A9", "40 23", "40 AA", "40 22",
                        "58 52", "58 54", "40 2B", "59 A7", "59 A8", "59 B2", "40 C6"):
                query("22 " + did, unsupported)
            return
        if case == "batteryInvalid":
            query("01 42", voltage(0xffff))
            for command, count in (("58 53", 2), ("40 B5", 22), ("59 AA", 1), ("40 AD", 26),
                                   ("40 A9", 9), ("40 23", 29), ("40 AA", 9), ("40 22", 74),
                                   ("58 52", 2), ("58 54", 1), ("40 2B", 6),
                                   ("59 A7", 2), ("59 A8", 1), ("59 B2", 2), ("40 C6", 6)):
                query("22 " + command, bytes.fromhex("62 " + command) + b"\xff" * count)
            return
        mv = {"batteryLow": 11999, "batteryLowIBS": 12000}.get(case, 12600)
        query("01 42", voltage(mv), split=True)
        if case in ("batteryLow", "batteryCancel"):
            return
        if case == "batteryInterrupted":
            expect(frame(kind, dst + bytes.fromhex("22 58 53")))
            sock.sendall(ack + frame(kind, bdc + bytes.fromhex("62 58 53 30 D4")))
            return
        if case == "batteryMalformed":
            query("22 58 53", bytes.fromhex("62 58 53 30"))
            return
        if case == "batteryWrongDID":
            query("22 58 53", bytes.fromhex("62 58 52 30 D4"))
            return
        storage = case in ("batteryStorage", "batteryLowTerminal", "batteryRawIBS")
        if case == "batterySensor" or storage:
            query("22 58 53", unsupported)
        else:
            query("22 58 53", bytes.fromhex("62 58 53") + struct.pack("!H", 11750 if case == "batteryLowIBS" else 12500))
        if case == "batteryLowIBS":
            return

        # Check both the record offsets and whether the separate quality DID is conditional.
        health = bytearray.fromhex("62 40 B5") + bytearray(22)
        health[22], health[23] = 81, 95
        if case == "batteryMalformedHealth":
            query("22 40 B5", health[:-1])
            return
        if case == "batterySeparate":
            query("22 40 B5", unsupported)
            query("22 59 AA", bytes.fromhex("62 59 AA 45"))
            query("22 59 AB", bytes.fromhex("62 59 AB 64"))
        elif case == "batteryZeroQuality":
            health[22:25] = bytes.fromhex("53 00 00")
            query("22 40 B5", health)
            query("22 59 AA", bytes.fromhex("62 59 AA 53"))
            query("22 59 AB", bytes.fromhex("62 59 AB 00"))
        elif case in ("batteryBadQuality", "batteryMissingQuality", "batteryNoHealth"):
            health[23] = 0
            query("22 40 B5", health)
            if case == "batteryNoHealth":
                query("22 59 AA", bytes.fromhex("62 59 AA 65"))
            else:
                query("22 59 AA", bytes.fromhex("62 59 AA 4D"))
                query("22 59 AB", unsupported if case == "batteryMissingQuality" else bytes.fromhex("62 59 AB 00"))
        else:
            query("22 40 B5", health)

        charge = bytearray.fromhex("62 40 AD") + bytearray(26)
        charge[3], charge[4] = (39 if case == "batterySeparate" else 74), 93
        if case == "batteryNoSOC":
            charge[4] = 0
        query("22 40 AD", unsupported if case == "batteryRecord" else charge)
        capacity = 92 if case == "batterySeparate" else 90
        query("22 40 A9", unsupported if case in ("batteryRecord", "batteryNoCapacity")
              else bytes.fromhex("62 40 A9") + bytes([capacity]) + bytes(8))
        if case in ("batteryRecord", "batteryNoSOC", "batteryNoCapacity"):
            # Conflicting fields must not overwrite a valid dedicated-DID reading.
            record = bytearray.fromhex("62 40 23") + bytearray(29)
            record[3] = 105 if case == "batteryNoSOC" else 90
            record[20] = {"batteryNoSOC": 100, "batteryNoCapacity": 32}.get(case, 74)
            query("22 40 23", record)
        if case == "batterySeparate":
            query("22 40 AA", unsupported)
            legacy = bytearray.fromhex("62 40 22") + bytearray(74)
            legacy[39:43] = struct.pack("!HH", 4554, 0xffff)
            query("22 40 22", legacy)
        else:
            count = {"batteryNoHistory": 0, "batteryOneChange": 1}.get(case, 2)
            query("22 40 AA", bytes.fromhex("62 40 AA") + struct.pack("!BHHHH", count, 7218, 3888, 200, 20))
        query("22 58 52", unsupported if case == "batterySensor" or storage
              else bytes.fromhex("62 58 52") + struct.pack("!H", 9700))
        no_temp = storage or case in ("batterySensor", "batteryPartialSensor", "batteryPartialStorage")
        query("22 58 54", unsupported if no_temp else bytes.fromhex("62 58 54 60"))
        if case in ("batterySensor", "batteryPartialSensor"):
            query("22 40 2B", bytes.fromhex("62 40 2B") + struct.pack("!hHH", -35, 26400, 2450))
        elif case == "batteryPartialStorage":
            # Only temperature is missing. No voltage or current fallback is permitted.
            query("22 40 2B", unsupported)
            query("22 59 A8", bytes.fromhex("62 59 A8 79"))
        elif storage:
            # The G28 returned a positive 402B response with no usable measurements.
            query("22 40 2B", bytes.fromhex("62 40 2B") + b"\xff" * 6 + bytes(22))
            terminal_mv = 11999 if case == "batteryLowTerminal" else 12540
            query("22 59 A7", bytes.fromhex("62 59 A7") + struct.pack("!H", terminal_mv))
            if case == "batteryLowTerminal":
                return
            if case == "batteryRawIBS":
                query("22 59 A8", bytes.fromhex("62 59 A8 FF"))
                query("22 59 B2", bytes.fromhex("62 59 B2 FF FF"))
                # Plausible figures with an undocumented flag must remain raw.
                query("22 40 C6", bytes.fromhex("62 40 C6 32 C8 FF 9C 17 01"))
            else:
                query("22 59 A8", bytes.fromhex("62 59 A8 79"))
                query("22 59 B2", bytes.fromhex("62 59 B2") + struct.pack("!H", 32675))
        return

    if case.startswith("pad"):
        def power(value):
            query("22 25 31", bytes([0x62, 0x25, 0x31, value]))

        query("22 F1 50", bytes.fromhex("62 F1 50 0F 20 50" if case == "padWrongID" else "62 F1 50 0F 26 80"))
        if case in ("padWrongID", "padManual"):
            return
        if case == "padWrongDID":
            query("22 25 31", bytes.fromhex("62 25 32 07"))
            return
        if case == "padNoState":
            query("22 25 31", bytes.fromhex("7F 22 31"))
            return
        if case in ("padAlready", "padLost", "padDriving"):
            power(10 if case == "padDriving" else 7)
            if case == "padLost":
                power(5)
            return
        power(5)
        if case == "padUnsupported":
            query("22 DC 56", bytes.fromhex("7F 22 31"))
            return
        clamp = {"padCranking": 11, "padAlreadyKL15": 10}.get(case, 6)
        query("22 DC 56", bytes([0x62, 0xDC, 0x56, clamp]))
        if case == "padCranking":
            return
        if case == "padAlreadyKL15":
            power(7)
            return
        power(10 if case == "padChanging" else 5)
        if case in ("padChanging", "padCancel"):
            return
        expect(frame(kind, dst + bytes.fromhex("31 01 10 01 0A 0A 43")))
        sock.sendall(ack)
        if case == "padDrop":
            return
        reply = {"padRefused": "7F 31 22", "padMalformed": "71 01 10 02"}.get(case, "71 01 10 01 0A")
        sock.sendall(frame(kind, src + bytes.fromhex(reply)))
        if case == "padActive":
            power(5)
            power(7)
        elif case == "padNotConfirmed":
            for _ in range(5):
                power(5)
        return

    def read_state(locked):
        ident = "62 F1 50 0F 20 50" if case == "wrongID" else "62 F1 50 0F 26 80 04 11"
        if case in ("limit", "limitClear"):
            ident = "62 F1 50 0F 26 80"
        query("22 F1 50", bytes.fromhex(ident), split=True)
        if case in ("wrongID", "wrongSource"):
            return
        status = bytearray.fromhex("62 E3 B6") + bytearray(65)
        status[10] = int(locked)
        if case in ("limit", "limitClear"):
            # Only FL_L set, eight FD bytes at the end, as recorded on this G28.
            status[-8:] = b"\xfd" * 8
        else:
            status[11] = 1  # Another output must never affect left high beam.
        query("22 E3 B6", status[:-1] if case == "short" else status)

    read_state(case != "healthy")
    if case in ("healthy", "wrongID", "wrongSource", "short"):
        return
    sock.sendall(frame(7 if doip else 0x12, b""))
    expect(frame(8 if doip else 0x13, bytes.fromhex("0E F3" if doip else "00 F4")))
    read_state(case != "changed")
    if case in ("changed", "cancel"):
        return
    expect(frame(kind, dst + bytes.fromhex("31 01 A5 33 07")))
    sock.sendall(ack)
    if case == "ackOnly":
        sock.settimeout(7)
        assert sock.recv(1) == b"", "request was retried"
        return
    if case == "dropped":
        return
    if case == "refused":
        sock.sendall(frame(kind, src + bytes.fromhex("7F 31 22")))
        return
    if case in ("limit", "limitClear"):
        sock.sendall(frame(kind, src + bytes.fromhex("71 01 A5 33 01")))
        read_state(case == "limit")
        return
    sock.sendall(frame(kind, src + bytes.fromhex("7F 31 78")))
    time.sleep(0.03)
    sock.sendall(frame(kind, src + bytes.fromhex("71 01 A5 33 00")))
    read_state(case == "stuck")


def main():
    with tempfile.TemporaryDirectory() as temp, socket.socket() as server:
        server.bind(("127.0.0.1", 0))
        server.settimeout(12)
        server.listen()
        binary = Path(temp) / "verify"
        sources = [ROOT / "G28Beam" / f"{name}.swift" for name in
                   ("Diagnostics", "DiagnosticMode", "WiredNetwork", "ENET", "LampScan", "Session")]
        subprocess.run(["swiftc", *sources, ROOT / "Tests/ConnectionChecks.swift",
                        ROOT / "Tests/main.swift", "-o", binary], check=True)
        process = subprocess.Popen([binary, temp, str(server.getsockname()[1]), *SCENARIOS], cwd=temp)
        try:
            for doip in (False, True):
                for case in SCENARIOS:
                    sock, _ = server.accept()
                    with sock:
                        sock.settimeout(4)
                        simulate(sock, doip, case)
                        if case.startswith(("pad", "battery", "lamp")) and case != "padDrop":
                            assert sock.recv(1) == b"", f"{case}: unexpected extra request"
            assert process.wait(timeout=10) == 0
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()


if __name__ == "__main__":
    main()
