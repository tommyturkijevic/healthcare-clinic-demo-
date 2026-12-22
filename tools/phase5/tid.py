"""Headless ThunderID sign-in for tests (authorization code + PKCE via the flow API), and the Act 5 token calls.
Adapted from public-sector-demo/tools/thunderid_client.py. Synthetic users only; tokens are never printed."""
import base64, hashlib, json, secrets, urllib.parse, urllib.request, urllib.error

TID = "http://idp.clinic.localhost:8080"
RESOURCE = "http://clinic.localhost/api"
SPA = "clinic-spa"
REDIRECT = "http://localhost:5175/callback"
TOKEN_TYPE = "urn:ietf:params:oauth:token-type:access_token"


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def req(method, url, data=None, form=False, headers=None):
    h = dict(headers or {})
    body = None
    if data is not None:
        body = urllib.parse.urlencode(data).encode() if form else json.dumps(data).encode()
        h["content-type"] = "application/x-www-form-urlencoded" if form else "application/json"
    r = urllib.request.Request(url, data=body, headers=h, method=method)
    try:
        with urllib.request.build_opener(_NoRedirect).open(r, timeout=60) as resp:
            return resp.status, resp.headers, resp.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.headers, e.read().decode()


def claims(tok):
    p = tok.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(p + "=" * (-len(p) % 4)))


def _flow(ex, action=None, inputs=None, challenge=None):
    body = {"executionId": ex}
    if challenge: body["challengeToken"] = challenge
    if action: body["action"] = action
    if inputs: body["inputs"] = inputs
    return json.loads(req("POST", f"{TID}/flow/execute", body)[2])


def user_token(username, password, scope="openid profile patients:read notes:draft"):
    v = secrets.token_urlsafe(48)
    c = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).rstrip(b"=").decode()
    q = dict(client_id=SPA, response_type="code", redirect_uri=REDIRECT, scope=scope, resource=RESOURCE, state="st",
             code_challenge=c, code_challenge_method="S256")
    _, h, _ = req("GET", f"{TID}/oauth2/authorize?" + urllib.parse.urlencode(q))
    loc = urllib.parse.parse_qs(urllib.parse.urlparse(h["location"]).query)
    auth_id, ex = loc["authId"][0], loc["executionId"][0]
    step = _flow(ex)
    action = step["data"]["actions"][0]["ref"] if step.get("data", {}).get("actions") else None
    res = _flow(ex, action, {"username": username, "password": password}, step.get("challengeToken"))
    if res.get("flowStatus") != "COMPLETE":
        raise RuntimeError(f"login failed: {json.dumps(res)[:300]}")
    ru = json.loads(req("POST", f"{TID}/oauth2/auth/callback", {"authId": auth_id, "assertion": res["assertion"]})[2])["redirect_uri"]
    code = urllib.parse.parse_qs(urllib.parse.urlparse(ru).query)["code"][0]
    j = json.loads(req("POST", f"{TID}/oauth2/token", dict(grant_type="authorization_code", code=code, client_id=SPA,
                                                          redirect_uri=REDIRECT, code_verifier=v), form=True)[2])
    if "access_token" not in j:
        raise RuntimeError(f"token error: {j}")
    return j["access_token"]


def _basic(cid, secret):
    return {"authorization": "Basic " + base64.b64encode(f"{cid}:{secret}".encode()).decode()}


def client_credentials(cid, secret, scope=None):
    d = dict(grant_type="client_credentials", resource=RESOURCE)
    if scope: d["scope"] = scope
    st, _, raw = req("POST", f"{TID}/oauth2/token", d, form=True, headers=_basic(cid, secret))
    return st, json.loads(raw)


def exchange(cid, secret, subject_token, scope, actor_token=None):
    d = dict(grant_type="urn:ietf:params:oauth:grant-type:token-exchange", subject_token=subject_token,
             subject_token_type=TOKEN_TYPE, resource=RESOURCE, scope=scope)
    if actor_token:
        d.update(actor_token=actor_token, actor_token_type=TOKEN_TYPE)
    st, _, raw = req("POST", f"{TID}/oauth2/token", d, form=True, headers=_basic(cid, secret))
    return st, json.loads(raw)
