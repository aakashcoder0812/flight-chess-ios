"""Register iPhone UDIDs with the Apple developer account (App Store Connect API). Idempotent."""
import os, sys, time, json, urllib.request, urllib.error
import jwt  # PyJWT

key_id, issuer, p8 = os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"], os.environ["ASC_KEY_P8"]
udids = [u.strip() for u in os.environ.get("DEVICE_UDIDS", "").split(",") if u.strip()]
token = jwt.encode({"iss": issuer, "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                   p8, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"})
H = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}

def call(method, path, body=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method, headers=H,
                                 data=json.dumps(body).encode() if body else None)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")

code, existing = call("GET", "/v1/devices?limit=200")
if code != 200:
    sys.exit(f"device list failed: {code} {existing}")
have = {d["attributes"]["udid"].upper() for d in existing["data"]}
print("registered already:", len(have))
for i, u in enumerate(udids):
    if u.upper() in have:
        print("ok (exists)", u[:8]); continue
    code, resp = call("POST", "/v1/devices", {"data": {"type": "devices", "attributes": {"name": f"FlightChess-{i+1}", "udid": u, "platform": "IOS"}}})
    print("register", u[:8], code, "" if code == 201 else resp)
    if code not in (201, 409):
        sys.exit(1)
