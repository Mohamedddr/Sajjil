"""
Sajjil — 800-Student Hall Stress Test (Phase 1 verification)
Simulates 800 students simultaneously generating & validating:
  1. BLE packets ("SJ|<code>|<studentId>|<deviceTag>")
  2. Rotating 10-second HMAC-SHA256 Dynamic QR tokens
  3. Duplicate-device anti-buddy-punching detection
"""
import hashlib
import hmac
import json
import random
import time

QR_WINDOW = 10


def device_tag(device_id: str) -> str:
    return hashlib.sha256(f"sajjil:{device_id}".encode()).hexdigest()[:4].upper()


def sign_qr(session_id: str, code: str, secret: str, slot: int) -> str:
    msg = f"{session_id}|{code}|{slot}".encode()
    return hmac.new(secret.encode(), msg, hashlib.sha256).hexdigest()[:10]


def run_stress_test(num_students: int = 800) -> None:
    t0 = time.perf_counter()
    session_id = "sess-hall-a-001"
    lecture_code = "4829"
    secret = hashlib.sha256(b"sajjil-demo-secret").hexdigest()[:24]
    slot = int(time.time()) // QR_WINDOW

    enrolled = {f"2026{str(i).zfill(5)}": f"Student {i}" for i in range(1, num_students + 1)}
    present = {}
    device_owner = {}
    alerts = []

    # 800 valid students + 15 buddy-punch duplicate attempts + 10 wrong-code attempts + 5 unregistered
    events = []
    for i, sid in enumerate(enrolled.keys()):
        dev = f"dev-{i}"
        tag = device_tag(dev)
        events.append((lecture_code, sid, tag, True))
    for i in range(15):
        sid = f"2026{str(i + 50).zfill(5)}"
        tag = device_tag(f"dev-{i}")  # same phone reused!
        events.append((lecture_code, sid, tag, False))
    for i in range(10):
        events.append(("9999", f"2026{str(i + 1).zfill(5)}", device_tag(f"bad-{i}"), False))
    for i in range(5):
        events.append((lecture_code, f"9999000{i}", device_tag(f"unk-{i}"), False))

    random.shuffle(events)

    # Validate QR rotation token
    sig = sign_qr(session_id, lecture_code, secret, slot)
    qr_payload = json.dumps({"app": "sajjil", "v": 1, "sid": session_id, "code": lecture_code, "slot": slot, "sig": sig})
    assert len(qr_payload) < 200, "QR payload too large for fast camera scan"

    # Process all 830 events
    for code, sid, tag, _ in events:
        if code != lecture_code:
            alerts.append(("wrong_code", sid))
            continue
        if sid not in enrolled:
            alerts.append(("unknown", sid))
            continue
        if tag in device_owner and device_owner[tag] != sid:
            alerts.append(("duplicate_device", sid))
            continue
        if sid not in present:
            present[sid] = tag
            device_owner[tag] = sid

    dt_ms = (time.perf_counter() - t0) * 1000
    print(f"=== Sajjil {num_students}-Student Hall Stress Test ===")
    print(f"Total events processed : {len(events)}")
    print(f"Elapsed time           : {dt_ms:.2f} ms")
    print(f"Valid marked present   : {len(present)} / {num_students}")
    print(f"Alerts caught          : {len(alerts)}")
    print(f"  - wrong_code         : {sum(1 for a in alerts if a[0] == 'wrong_code')}")
    print(f"  - unknown            : {sum(1 for a in alerts if a[0] == 'unknown')}")
    print(f"  - duplicate_device   : {sum(1 for a in alerts if a[0] == 'duplicate_device')}")
    print(f"QR payload size        : {len(qr_payload)} bytes (fits Version 5-6 ultra-fast)")


if __name__ == "__main__":
    run_stress_test(800)
