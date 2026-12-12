// ID3Maps Worker — M0 build hosting + signing delivery.
//
// Public:
//   GET  /                → install page (itms-services)
//   GET  /manifest.plist  → OTA manifest pointing at /app.ipa
//   GET  /app.ipa         → the signed Ad Hoc IPA (from KV)
//
// CI (authenticated by GitHub Actions OIDC for this repo):
//   GET  /ci/signing      → returns SIGNING_BUNDLE_B64 (cert + profile) for the runner
//   POST /ci/upload?build=N&version=V&notes=... → stores the uploaded IPA + metadata
//
// No pre-shared secret lives in the public repo: the runner proves its identity
// with a short-lived GitHub OIDC token, which this Worker verifies against
// GitHub's JWKS and the expected repository + audience claims.

const GH_ISSUER = "https://token.actions.githubusercontent.com";
const JWKS_URL = `${GH_ISSUER}/.well-known/jwks`;

let jwksCache = null;
let jwksCacheAt = 0;

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const p = url.pathname;
    try {
      if (p === "/" || p === "/index.html") return installPage(request, env);
      if (p === "/manifest.plist") return manifest(request, env);
      if (p === "/app.ipa") return serveIpa(env);
      if (p === "/ci/signing") return ciSigning(request, env);
      if (p === "/ci/upload") return ciUpload(request, env);
      if (p === "/icon.png") return servePng(env);
      if (p === "/oauth/start") return oauthStart(request, env);
      if (p === "/oauth/callback") return oauthCallback(request, env);
      if (p === "/smartcar/webhook") return smartcarWebhook(request, env);
      if (p === "/status") return statusEndpoint(request, env, ctx);
      if (p === "/learn") return learnEndpoint(request, env);
      if (p === "/trim") return trimEndpoint(request, env);
      if (p === "/shape") return shapeEndpoint(request, env);
      if (p === "/trips") return tripsEndpoint(request, env);
      if (p === "/gps") return gpsEndpoint(request, env);
      if (p === "/drive") return driveEndpoint(request, env);
      if (p === "/obd") return obdEndpoint(request, env);
      if (p === "/log") return logEndpoint(request, env);
      if (p === "/health") return new Response("ok", { status: 200 });
      return new Response("Not found", { status: 404 });
    } catch (e) {
      return new Response("error: " + (e && e.message ? e.message : String(e)), { status: 500 });
    }
  },

  // Cron (every 5 min): while the car is charging, sample it so we can learn the
  // real charging curve. Idle cars are NOT polled (webhooks + /status cover that).
  async scheduled(event, env, ctx) {
    ctx.waitUntil(cronTick(env));
  },
};

// ---------- public ----------

async function meta(env) {
  const m = await env.STATE.get("meta", "json");
  return m || null;
}

async function installPage(request, env) {
  const origin = new URL(request.url).origin;
  const m = await meta(env);
  const ver = m ? `${m.version} (build ${m.build})` : "– endnu intet build –";
  const when = m ? new Date(m.uploadedAt).toLocaleString("da-DK") : "";
  const canInstall = !!m;
  const link = `itms-services://?action=download-manifest&amp;url=${origin}/manifest.plist`;
  const html = `<!doctype html><html lang="da"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Installér VW ID.3 Maps</title>
<style>
 :root{color-scheme:light dark}
 body{font-family:-apple-system,system-ui,sans-serif;max-width:32rem;margin:0 auto;padding:2rem 1rem;line-height:1.5}
 h1{font-size:1.5rem}
 .btn{display:block;text-align:center;background:#0a84ff;color:#fff;text-decoration:none;
      padding:1rem;border-radius:12px;font-size:1.2rem;font-weight:600;margin:1.5rem 0}
 .btn.off{background:#8884;color:#8a8a8a;pointer-events:none}
 .muted{color:#8a8a8a;font-size:.9rem}
 code{background:#8883;padding:.1em .3em;border-radius:5px}
</style></head><body>
<h1>VW ID.3 Maps</h1>
<p>Build: <b>${ver}</b>${when ? ` · ${when}` : ""}</p>
<p>Åbn denne side i <b>Safari på iPhonen</b> og tryk:</p>
<a class="btn${canInstall ? "" : " off"}" href="${canInstall ? link : "#"}">Installér appen</a>
<p class="muted">Efter installation: <b>Indstillinger → Generelt → VPN og enhedsadministration</b> →
stol på udvikleren, før du åbner appen første gang.</p>
<p class="muted">Derefter: Apple Maps → din profil → <b>Køretøjer</b> → se om «VW ID.3» dukker op,
og planlæg en lang rute (fx København–Aarhus) for at se, om der foreslås ladestop.</p>
</body></html>`;
  return new Response(html, { headers: { "content-type": "text/html; charset=utf-8" } });
}

async function manifest(request, env) {
  const origin = new URL(request.url).origin;
  const m = await meta(env);
  const version = m ? m.version : "0.1.0";
  const plist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>items</key><array><dict>
  <key>assets</key><array>
    <dict>
      <key>kind</key><string>software-package</string>
      <key>url</key><string>${origin}/app.ipa</string>
    </dict>
    <dict>
      <key>kind</key><string>display-image</string>
      <key>url</key><string>${origin}/icon.png</string>
    </dict>
    <dict>
      <key>kind</key><string>full-size-image</string>
      <key>url</key><string>${origin}/icon.png</string>
    </dict>
  </array>
  <key>metadata</key><dict>
    <key>bundle-identifier</key><string>com.porsche.one</string>
    <key>bundle-version</key><string>${version}</string>
    <key>kind</key><string>software</string>
    <key>title</key><string>VW ID.3 Maps</string>
  </dict>
</dict></array></dict></plist>`;
  return new Response(plist, { headers: { "content-type": "text/xml; charset=utf-8" } });
}

async function serveIpa(env) {
  const ipa = await env.STATE.get("ipa", "arrayBuffer");
  if (!ipa) return new Response("No build uploaded yet", { status: 404 });
  return new Response(ipa, {
    headers: {
      "content-type": "application/octet-stream",
      "content-disposition": 'attachment; filename="ID3Maps.ipa"',
    },
  });
}

// ---------- CI (OIDC-gated) ----------

async function ciSigning(request, env) {
  const claims = await requireOIDC(request, env);
  if (claims instanceof Response) return claims;
  // Stored in KV (too large for a Worker secret); only reachable via this
  // OIDC-gated endpoint, never publicly.
  const bundle = await env.STATE.get("signing_b64");
  if (!bundle) return new Response("signing bundle not configured", { status: 503 });
  return new Response(bundle, { headers: { "content-type": "text/plain" } });
}

async function ciUpload(request, env) {
  if (request.method !== "POST") return new Response("POST only", { status: 405 });
  const claims = await requireOIDC(request, env);
  if (claims instanceof Response) return claims;
  const url = new URL(request.url);
  const body = await request.arrayBuffer();
  if (!body || body.byteLength < 1000) return new Response("empty/small ipa", { status: 400 });
  await env.STATE.put("ipa", body); // CI: must fail loudly
  const m = {
    version: url.searchParams.get("version") || "0.1.0",
    build: url.searchParams.get("build") || "?",
    notes: url.searchParams.get("notes") || "",
    uploadedAt: Date.now(),
    bytes: body.byteLength,
  };
  await env.STATE.put("meta", JSON.stringify(m)); // CI: must fail loudly
  return new Response(JSON.stringify({ ok: true, ...m }), {
    headers: { "content-type": "application/json" },
  });
}

// ---------- OIDC verification ----------

async function requireOIDC(request, env) {
  const auth = request.headers.get("authorization") || "";
  const m = auth.match(/^Bearer\s+(.+)$/i);
  if (!m) return new Response("missing bearer token", { status: 401 });
  try {
    const claims = await verifyGithubOIDC(m[1]);
    if (claims.iss !== GH_ISSUER) return new Response("bad iss", { status: 403 });
    if (env.OIDC_AUDIENCE && claims.aud !== env.OIDC_AUDIENCE) return new Response("bad aud", { status: 403 });
    if (env.GH_REPO && claims.repository !== env.GH_REPO) return new Response("bad repo", { status: 403 });
    return claims;
  } catch (e) {
    return new Response("oidc verify failed: " + (e && e.message ? e.message : String(e)), { status: 403 });
  }
}

async function getJwks() {
  const now = Date.now();
  if (jwksCache && now - jwksCacheAt < 3600_000) return jwksCache;
  const res = await fetch(JWKS_URL, { cf: { cacheTtl: 3600 } });
  if (!res.ok) throw new Error("jwks fetch " + res.status);
  jwksCache = await res.json();
  jwksCacheAt = now;
  return jwksCache;
}

function b64urlToBytes(s) {
  s = s.replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function verifyGithubOIDC(token) {
  const parts = token.split(".");
  if (parts.length !== 3) throw new Error("not a jwt");
  const header = JSON.parse(new TextDecoder().decode(b64urlToBytes(parts[0])));
  const payload = JSON.parse(new TextDecoder().decode(b64urlToBytes(parts[1])));
  if (header.alg !== "RS256") throw new Error("alg " + header.alg);

  const jwks = await getJwks();
  const jwk = (jwks.keys || []).find((k) => k.kid === header.kid);
  if (!jwk) throw new Error("kid not found");

  const key = await crypto.subtle.importKey(
    "jwk",
    { kty: jwk.kty, n: jwk.n, e: jwk.e, alg: "RS256", ext: true },
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"]
  );
  const data = new TextEncoder().encode(parts[0] + "." + parts[1]);
  const sig = b64urlToBytes(parts[2]);
  const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, sig, data);
  if (!ok) throw new Error("bad signature");

  const now = Math.floor(Date.now() / 1000);
  if (payload.exp && now > payload.exp + 60) throw new Error("expired");
  if (payload.nbf && now < payload.nbf - 60) throw new Error("not yet valid");
  return payload;
}


const ICON_B64 = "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";
function servePng() {
  const bin = atob(ICON_B64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return new Response(bytes, { headers: { "content-type": "image/png", "cache-control": "public, max-age=86400" } });
}

// ---------- Smartcar OAuth + webhook (M1) ----------

const SC_CONNECT = "https://connect.smartcar.com/oauth/authorize";
const SC_SCOPE = "read_battery read_charge read_vehicle_info";

// v3 Connect flow: redirect with the application_id and response_type=none
// (no auth-code exchange — the v2 per-vehicle token flow is deprecated Dec 2026).
// On success Smartcar redirects back with ?user_id=..., which we store.
async function oauthStart(request, env) {
  if (!env.SMARTCAR_APPLICATION_ID) return new Response("SMARTCAR_APPLICATION_ID not set", { status: 503 });
  const origin = new URL(request.url).origin;
  const params = new URLSearchParams({
    response_type: "none", // hosted flow; data arrives via webhook, not a callback
    application_id: env.SMARTCAR_APPLICATION_ID,
    scope: SC_SCOPE,
    mode: env.SMARTCAR_MODE || "live",
    external_id: "id3maps",
  });
  // Only add our callback if a redirect URI has been registered in Smartcar.
  if (env.SMARTCAR_USE_REDIRECT === "1") {
    params.set("response_type", "none");
    params.set("redirect_uri", `${origin}/oauth/callback`);
  }
  return Response.redirect(`${SC_CONNECT}?${params.toString()}`, 302);
}

async function oauthCallback(request, env) {
  const url = new URL(request.url);
  const err = url.searchParams.get("error");
  if (err) return htmlMsg("Afvist", `Smartcar returnerede: ${err} — ${url.searchParams.get("error_description") || ""}`);
  const userId = url.searchParams.get("user_id");
  if (!userId) return htmlMsg("Mangler user_id", "Ingen user_id i callback. Tjek at redirect-URI og application_id er korrekte.");
  await kvPut(env, "smartcar_user_id", userId);
  await kvPut(env, "smartcar_connection", JSON.stringify({ userId, connectedAt: Date.now() }));
  return htmlMsg("Forbundet ✅", "Din bil er koblet til. Du kan lukke denne side. Næste skridt (jeg guider dig) er at tilføje en webhook i Smartcar-dashboardet, så batteriniveauet skubbes hertil.");
}

function htmlMsg(title, msg) {
  return new Response(
    `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">` +
    `<div style="font-family:-apple-system,system-ui,sans-serif;max-width:32rem;margin:3rem auto;padding:0 1rem">` +
    `<h1>${title}</h1><p>${msg}</p></div>`,
    { headers: { "content-type": "text/html; charset=utf-8" } }
  );
}

async function hmacHex(key, msg) {
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(key),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(msg));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function smartcarWebhook(request, env) {
  if (request.method !== "POST") return new Response("POST only", { status: 405 });
  const amt = env.SMARTCAR_AMT;
  if (!amt) return new Response("SMARTCAR_AMT not set", { status: 503 });
  const raw = await request.text();
  let evt;
  try { evt = JSON.parse(raw); } catch { return new Response("bad json", { status: 400 }); }

  // VERIFY handshake: echo HMAC of the challenge.
  if (evt.eventType === "VERIFY") {
    const challenge = evt?.data?.challenge || "";
    return new Response(JSON.stringify({ challenge: await hmacHex(amt, challenge) }),
      { headers: { "content-type": "application/json" } });
  }

  // All other events must carry a valid SC-Signature over the raw body.
  const sig = request.headers.get("SC-Signature") || "";
  const expect = await hmacHex(amt, raw);
  if (sig.toLowerCase() !== expect.toLowerCase()) return new Response("bad signature", { status: 401 });

  // Smartcar's "Test webhook" button sends a fake Tesla (mode TEST, SoC 78 %).
  // Never let that reach the snapshot Maps reads.
  const isTest = String(evt?.meta?.mode || "").toUpperCase() === "TEST" || evt?.data?.vehicle?.mode === "test";
  if (isTest) {
    await kvPut(env, "smartcar_last_test_event", raw);
    return new Response("ok", { status: 200 });
  }

  if (evt.eventType !== "VEHICLE_STATE") {
    await kvPut(env, "smartcar_last_other_event", raw); // e.g. VEHICLE_ERROR for signals the car lacks
    return new Response("ok", { status: 200 });
  }
  await kvPut(env, "smartcar_last_event", raw);
  const snap = extractSnapshot(evt);
  if (snap) {
    snap.source = "webhook";
    await storeSnapshotIfNewer(env, snap);
  }
  return new Response("ok", { status: 200 });
}

// Keep whichever measurement is newest (webhook pushes and polls race).
async function storeSnapshotIfNewer(env, snap) {
  if (!memSnap || (snap.measuredAt || 0) > (memSnap.measuredAt || 0)) memSnap = snap;
  else if (snap.measuredAt === memSnap.measuredAt) memSnap = { ...memSnap, ...snap }; // poll adds power etc.
  const cur = await env.STATE.get("snapshot", "json");
  if (cur && cur.measuredAt && snap.measuredAt && cur.measuredAt > snap.measuredAt) return false;
  // A webhook knows nothing about the charge type: keep what the last poll found while charging continues.
  if (cur && cur.charging === true && snap.charging === true && !snap.chargeKind && cur.chargeKind) snap.chargeKind = cur.chargeKind;
  // ... and the time to full: count the last known value down (it is refreshed by the next poll).
  if (cur && cur.charging === true && snap.charging === true && typeof snap.minutesToFull !== "number" && typeof cur.minutesToFull === "number") {
    const base = typeof cur.minutesToFullAt === "number" ? cur.minutesToFullAt : cur.measuredAt;
    const left = Math.round(cur.minutesToFull - ((snap.measuredAt || Date.now()) - base) / 60000);
    if (left > 0) { snap.minutesToFull = cur.minutesToFull; snap.minutesToFullAt = base; }
  }
  if (snap.charging === true && typeof snap.minutesToFull === "number" && typeof snap.minutesToFullAt !== "number") snap.minutesToFullAt = snap.measuredAt;
  // Same measurement again (polls while parked): nothing new, so spend no KV writes (free tier: 1000/day).
  if (cur && cur.measuredAt === snap.measuredAt && ["soc", "charging", "wattageW", "odometerKm", "rangeKm", "minutesToFull", "chargeKind", "connector"]
      .every(k => cur[k] === snap[k])) return false;
  await kvPut(env, "snapshot", JSON.stringify(snap));
  await learn(env, snap);
  return true;
}

// Parse a VEHICLE_STATE event per Smartcar's documented shape:
// data.signals[] where each has { code, name, group, body:{unit,value}, meta }.
// SoC code = "tractionbattery-stateofcharge" (value in percent).
function extractSnapshot(evt) {
  const signals = (evt && evt.data && Array.isArray(evt.data.signals)) ? evt.data.signals : [];
  const by = {};
  for (const s of signals) if (s && s.code) by[s.code] = s;

  const soc = by["tractionbattery-stateofcharge"];
  if (!soc || !soc.body || typeof soc.body.value !== "number") return null;

  const out = { receivedAt: Date.now() };
  out.soc = soc.body.value > 1.5 ? soc.body.value / 100 : soc.body.value; // -> 0..1

  const range = by["tractionbattery-range"];
  if (range && range.body && typeof range.body.value === "number") out.rangeKm = range.body.value;

  const charging = by["charge-ischarging"];
  if (charging && charging.body && typeof charging.body.value === "boolean") out.charging = charging.body.value;

  const odo = by["odometer-traveleddistance"];
  if (odo && odo.body && typeof odo.body.value === "number" && odo.status?.value === "SUCCESS") {
    out.odometerKm = odo.body.unit === "miles" ? odo.body.value * 1.609344 : odo.body.value;
  }
  const watt = by["charge-wattage"];
  if (watt && watt.body && typeof watt.body.value === "number" && watt.status?.value === "SUCCESS") out.wattageW = watt.body.value;

  // Prefer the OEM measurement time of the SoC signal.
  const t = soc.meta && (soc.meta.oemUpdatedAt || soc.meta.retrievedAt);
  const parsed = typeof t === "number" ? t : (typeof t === "string" ? Date.parse(t) : NaN);
  out.measuredAt = isNaN(parsed) ? Date.now() : parsed;
  return out;
}

// ---------- Smartcar polling (v3, M2M app token) ----------

const SC_IAM = "https://iam.smartcar.com/oauth2/token";
const SC_API = "https://vehicle.api.smartcar.com/v3";
const POLL_MIN_INTERVAL_MS = 3 * 60 * 1000; // never poll more often than this

async function scAppToken(env) {
  const cached = await env.STATE.get("sc_app_token", "json");
  if (cached && cached.expiresAt > Date.now() + 60_000) return cached.token;
  if (!env.SMARTCAR_CLIENT_ID || !env.SMARTCAR_CLIENT_SECRET) throw new Error("smartcar client credentials not set");
  const res = await fetch(SC_IAM, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "client_credentials",
      client_id: env.SMARTCAR_CLIENT_ID,
      client_secret: env.SMARTCAR_CLIENT_SECRET,
    }).toString(),
  });
  if (!res.ok) throw new Error("smartcar token HTTP " + res.status);
  const j = await res.json();
  const ttl = Math.max(60, (j.expires_in || 3600) - 120);
  await kvPut(env, "sc_app_token", JSON.stringify({ token: j.access_token, expiresAt: Date.now() + ttl * 1000 }), { expirationTtl: ttl });
  return j.access_token;
}

// Find the live, active connection (vehicle id + user id) and cache it.
async function scVehicle(env, token, forceRefresh) {
  if (!forceRefresh) {
    const cached = await env.STATE.get("sc_vehicle", "json");
    if (cached) return cached;
  }
  const res = await fetch(`${SC_API}/connections`, { headers: { authorization: `Bearer ${token}` } });
  if (!res.ok) throw new Error("smartcar connections HTTP " + res.status);
  const j = await res.json();
  const c = (j.data || []).find((x) => x.attributes?.status?.name === "ACTIVE" && x.attributes?.vehicle?.mode === "live");
  if (!c) throw new Error("no active live connection");
  const v = { vehicleId: c.relationships.vehicle.data.id, userId: c.relationships.user.data.id };
  await kvPut(env, "sc_vehicle", JSON.stringify(v), { expirationTtl: 86400 });
  return v;
}

async function scSignal(token, v, code) {
  const res = await fetch(`${SC_API}/vehicles/${v.vehicleId}/signals/${code}`, {
    headers: { authorization: `Bearer ${token}`, "sc-user-id": v.userId },
  });
  if (!res.ok) return { httpError: res.status };
  const j = await res.json();
  return { attrs: j.data?.attributes || {}, meta: j.data?.meta || {} };
}

async function pollSmartcar(env, retried) {
  memLastPoll = Date.now();
  await kvPut(env, "last_poll_at", String(Date.now()));
  const token = await scAppToken(env);
  const v = await scVehicle(env, token, !!retried);
  const needCap = !(await env.STATE.get("sc_capacity"));
  const prevSnap = await env.STATE.get("snapshot", "json");
  const wantWatt = prevSnap?.charging === true; // power is only meaningful while charging
  const skipTemp = !!(await env.STATE.get("temp_unavailable"));
  const [soc, range, chg, cap, odo, watt, temp, energy, ttc, conn] = await Promise.all([
    scSignal(token, v, "tractionbattery-stateofcharge"),
    scSignal(token, v, "tractionbattery-range"),
    scSignal(token, v, "charge-ischarging"),
    needCap ? scSignal(token, v, "tractionbattery-nominalcapacity") : Promise.resolve(null),
    scSignal(token, v, "odometer-traveleddistance"), // ERROR until the owner grants the permission
    wantWatt ? scSignal(token, v, "charge-wattage") : Promise.resolve(null),
    skipTemp ? Promise.resolve(null) : scSignal(token, v, "climate-externaltemperature"),
    wantWatt ? scSignal(token, v, "charge-energyadded") : Promise.resolve(null),
    wantWatt ? scSignal(token, v, "charge-timetocomplete") : Promise.resolve(null),
    wantWatt ? scSignal(token, v, "charge-chargingconnectortype") : Promise.resolve(null),
  ]);
  if (temp) {
    const tv = temp.attrs?.body;
    if (temp.attrs?.status?.value === "SUCCESS" && typeof tv?.value === "number") {
      const c = String(tv.unit || "").toLowerCase().startsWith("f") ? (tv.value - 32) * 5 / 9 : tv.value;
      const when = Date.parse(temp.meta?.oemUpdatedAt || "");
      const rounded = Math.round(c * 10) / 10;
      const prevTemp = await env.STATE.get("car_temp", "json");
      if (!prevTemp || prevTemp.t !== rounded) {
        await kvPut(env, "car_temp", JSON.stringify({ t: rounded, at: isNaN(when) ? Date.now() : when }));
      }
    } else {
      // Not enabled / not permitted / car can't report it: don't ask again for 30 min.
      await kvPut(env, "temp_unavailable", "1", { expirationTtl: 1800 });
    }
  }
  if (cap && cap.attrs?.body && typeof cap.attrs.body.capacity === "number") {
    // Gross kWh as selected in Smartcar Connect (e.g. 82 for an ID.3 Pro S).
    await kvPut(env, "sc_capacity", String(cap.attrs.body.capacity), { expirationTtl: 86400 });
  }
  if (soc.httpError && !retried) return pollSmartcar(env, true); // ids may be stale after a reconnect
  if (soc.httpError) throw new Error("soc HTTP " + soc.httpError);
  if (soc.attrs.status?.value !== "SUCCESS" || typeof soc.attrs.body?.value !== "number") {
    throw new Error("soc status " + (soc.attrs.status?.value || "?") + " " + JSON.stringify(soc.attrs.status?.error || ""));
  }
  const snap = { receivedAt: Date.now(), source: "poll" };
  snap.soc = soc.attrs.body.value / 100;
  const t = Date.parse(soc.meta.oemUpdatedAt || soc.meta.retrievedAt || "");
  snap.measuredAt = isNaN(t) ? Date.now() : t;
  if (range.attrs?.body && typeof range.attrs.body.value === "number") {
    const km = range.attrs.body.unit === "miles" ? range.attrs.body.value * 1.609344 : range.attrs.body.value;
    snap.rangeKm = Math.round(km * 10) / 10;
  }
  if (chg.attrs?.body && typeof chg.attrs.body.value === "boolean") snap.charging = chg.attrs.body.value;
  if (odo?.attrs?.status?.value === "SUCCESS" && typeof odo.attrs.body?.value === "number") {
    snap.odometerKm = odo.attrs.body.unit === "miles" ? odo.attrs.body.value * 1.609344 : odo.attrs.body.value;
  }
  if (watt?.attrs?.status?.value === "SUCCESS" && typeof watt.attrs.body?.value === "number") snap.wattageW = watt.attrs.body.value;
  if (energy?.attrs?.status?.value === "SUCCESS" && typeof energy.attrs.body?.value === "number") {
    snap.energyAddedKwh = energy.attrs.body.unit === "wh" ? energy.attrs.body.value / 1000 : energy.attrs.body.value;
  }
  if (ttc?.attrs?.status?.value === "SUCCESS" && typeof ttc.attrs.body?.value === "number" && ttc.attrs.body.value > 0) {
    snap.minutesToFull = Math.round(ttc.attrs.body.value);
  }
  if (conn?.attrs?.status?.value === "SUCCESS" && typeof conn.attrs.body?.value === "string") snap.connector = conn.attrs.body.value;
  if (snap.charging) snap.chargeKind = classifyCharge(snap.connector, snap.wattageW);
  await storeSnapshotIfNewer(env, snap);
  if (await env.STATE.get("last_poll_error")) await kvPut(env, "last_poll_error", "");
  return snap;
}

async function pollSafely(env) {
  try { return await pollSmartcar(env); }
  catch (e) { await kvPut(env, "last_poll_error", `${new Date().toISOString()} ${e.message || e}`); return null; }
}

// ---------- Learning from real driving and charging ----------
//
// Consumption (needs Odometer permission): every new measurement is compared with
// the previous one. Intervals where the car drove (odometer up), was not charging
// and SoC only fell are accumulated; a trip chunk is committed once it covers
// >= 25 km (SoC steps telescope, so quantisation error stays ~1 pp per chunk).
// Totals are kept per 5 C temperature band with slow forgetting.
//
// Charging: samples (SoC, kW) collected during a session are committed at the
// session's end -- but only for DC sessions (peak > 12 kW), so slow AC charging
// never pollutes the DC curve. The learned curve uses the 80th percentile of the
// last 10 samples per SoC decile and per temperature band: that approximates the
// car's own limit rather than a weak charger's.

const KM_CHUNK = 25;
const DC_MIN_KW = 12;

function tempBand(t) { return typeof t === "number" ? String(Math.floor(t / 5) * 5) : "na"; }

async function netCapacityKwh(env) {
  const gross = Number(await env.STATE.get("sc_capacity")) || 82;
  return Math.round(gross * 0.94);
}

async function learn(env, snap) {
  try {
    const log = (await env.STATE.get("measure_log", "json")) || [];
    const prevEntry = log[log.length - 1];
    log.push({ t: snap.measuredAt, soc: snap.soc, odo: snap.odometerKm ?? null, ch: snap.charging ?? null, kw: snap.wattageW ?? null, src: snap.source });
    // Diagnostic only: save at most every 2 min unless something structural changed (KV writes are scarce;
    // a fast charge reports every 1 pp, ~every 35 s). The charge session keeps its own samples.
    const structural = !prevEntry || prevEntry.ch !== (snap.charging ?? null) || prevEntry.odo !== (snap.odometerKm ?? null);
    if (structural || snap.measuredAt - (prevEntry?.savedAt ?? prevEntry?.t ?? 0) >= 2 * 60 * 1000) {
      log[log.length - 1].savedAt = snap.measuredAt;
      await kvPut(env, "measure_log", JSON.stringify(log.slice(-200)));
    }
    const t = (await outdoorTempInfo(env, null)).t;
    // Remember when the car last drove: a battery that was just driven charges much faster than a cold one.
    if (prevEntry && typeof prevEntry.odo === "number" && typeof snap.odometerKm === "number"
        && snap.odometerKm - prevEntry.odo >= 0.3 && snap.charging !== true) {
      const rd = await env.STATE.get("recent_drive", "json");
      if (!rd || snap.measuredAt - rd.at > 5 * 60 * 1000) await kvPut(env, "recent_drive", JSON.stringify({ at: snap.measuredAt }));
    }
    // VW often sends the last odometer step minutes after the car stopped (21 Nov: 27 km logged,
    // 58 km driven; the rest arrived with the charging start). Give it to the trip that just ended.
    const late = await lateOdometer(env, snap, prevEntry);
    await trackTrip(env, snap, late ? { ...prevEntry, odo: snap.odometerKm } : prevEntry, t, log);
    await learnConsumption(env, snap, t);
    await learnCharging(env, snap, t, log);
  } catch (e) {
    await kvPut(env, "learn_error", `${new Date().toISOString()} ${e.message || e}`);
  }
}

async function learnConsumption(env, snap, tempC) {
  if (typeof snap.odometerKm !== "number") return;
  const prev = await env.STATE.get("learn_anchor", "json");
  const cur = { soc: snap.soc, odo: snap.odometerKm, t: snap.measuredAt, charging: !!snap.charging };
  if (prev && cur.t <= prev.t) return; // not newer information
  // While parked or charging nothing moves: skip the write unless the odometer or charging state
  // changed, or the anchor is older than 30 min (saves hundreds of KV writes per fast charge).
  const moved = !prev || prev.odo !== cur.odo || prev.charging !== cur.charging || cur.t - prev.t > 30 * 60 * 1000;
  if (!moved) return;
  await kvPut(env, "learn_anchor", JSON.stringify(cur));
  if (!prev) return;

  const dKm = cur.odo - prev.odo;
  let dSoc = prev.soc - cur.soc;
  if (dSoc < 0 && dSoc >= -0.02) dSoc = 0; // up to 2 pp "rise" = regen / rounding jitter, not a charge
  await learnSpeed(env, { dKm, dSoc, dt: cur.t - prev.t, charging: prev.charging || cur.charging }, tempC);
  const parkedOrBad = prev.charging || cur.charging || dKm < 0.5 || dKm > 600 || dSoc < -0.005 || dSoc > 0.6
    || cur.t - prev.t > 36 * 3600 * 1000;
  let pending = await env.STATE.get("learn_pending", "json");
  if (parkedOrBad) {
    // A pure parking gap (no distance, no charging) keeps the chunk going; anything else breaks it.
    const justParked = dKm < 0.5 && !prev.charging && !cur.charging && dSoc > -0.005;
    if (!justParked && pending) await env.STATE.delete("learn_pending");
    return;
  }
  const net = await netCapacityKwh(env);
  pending = pending || { kwh: 0, km: 0, band: tempBand(tempC) };
  pending.kwh += Math.max(0, dSoc) * net;
  pending.km += dKm;
  if (pending.km < KM_CHUNK) { await kvPut(env, "learn_pending", JSON.stringify(pending)); return; }

  await env.STATE.delete("learn_pending");
  const cons = (pending.kwh / pending.km) * 100;
  if (cons < 9 || cons > 40) return; // implausible: discard (e.g. an unseen charge in between)
  const all = (await env.STATE.get("learn_cons", "json")) || {};
  const b = all[pending.band] || { kwh: 0, km: 0 };
  b.kwh += pending.kwh; b.km += pending.km;
  if (b.km > 600) { b.kwh *= 0.8; b.km *= 0.8; } // forget old driving slowly
  all[pending.band] = b;
  await kvPut(env, "learn_cons", JSON.stringify(all));
}

// Consumption by driving speed. Measurements arrive every ~2 min while driving, so
// consecutive intervals are pooled into ~6 min windows (odometer is whole km), then
// classified by the window's average speed and added to that class's totals.
const SPEED_WIN_MS = 6 * 60 * 1000;
const SPEED_GAP_MS = 12 * 60 * 1000;

function speedClass(kmh) { return kmh < 55 ? "city" : kmh < 95 ? "road" : "motorway"; }

async function learnSpeed(env, iv, tempC) {
  let w = await env.STATE.get("learn_speed_win", "json");
  if (iv.charging || iv.dt <= 0 || iv.dt > SPEED_GAP_MS || iv.dKm < 0 || iv.dKm > 60 || iv.dSoc < 0) {
    if (w) await env.STATE.delete("learn_speed_win");
    return;
  }
  const net = await netCapacityKwh(env);
  w = w || { kwh: 0, km: 0, ms: 0, band: tempBand(tempC) };
  w.kwh += iv.dSoc * net; w.km += iv.dKm; w.ms += iv.dt;
  if (w.ms < SPEED_WIN_MS) { await kvPut(env, "learn_speed_win", JSON.stringify(w)); return; }
  await env.STATE.delete("learn_speed_win");
  if (w.km < 3) return; // standing still or parked: nothing to learn from
  const cls = speedClass(w.km / (w.ms / 3600000));
  const all = (await env.STATE.get("learn_cons_speed", "json")) || {};
  const band = (all[w.band] = all[w.band] || {});
  const c = (band[cls] = band[cls] || { kwh: 0, km: 0, ms: 0 });
  c.kwh += w.kwh; c.km += w.km; c.ms += w.ms;
  if (c.km > 400) { c.kwh *= 0.8; c.km *= 0.8; c.ms *= 0.8; }
  await kvPut(env, "learn_cons_speed", JSON.stringify(all));
}

async function learnedSpeedConsumption(env, tempC) {
  const band = ((await kvJsonCached(env, "learn_cons_speed")) || {})[tempBand(tempC)];
  const out = {};
  for (const [cls, c] of Object.entries(band || {})) {
    if (c.km >= 15) out[cls] = { kwhPer100: Math.round((c.kwh / c.km) * 1000) / 10, km: Math.round(c.km), avgKmh: Math.round(c.km / (c.ms / 3600000)) };
  }
  return out;
}

async function learnedConsumption(env, tempC) {
  const b = ((await kvJsonCached(env, "learn_cons")) || {})[tempBand(tempC)];
  if (!b || b.km < 40) return null;
  return { value: Math.round((b.kwh / b.km) * 1000) / 10, km: Math.round(b.km) };
}

// Was the car driven (>= 8 km in the hour before `startMs`)? Then the battery is warm.
function detectWarm(log, startMs) {
  const win = (log || []).filter((e) => typeof e.odo === "number" && e.t <= startMs && e.t >= startMs - 60 * 60 * 1000);
  if (win.length < 2) return false;
  const odos = win.map((e) => e.odo);
  return Math.max(...odos) - Math.min(...odos) >= 8;
}

// Average power per SoC decile for ONE session, from energy over time between consecutive samples.
// This cancels the 1 pp quantisation noise of single derived samples (63..113 kW around a true 85).
function sessionDecileKw(samples, netKwh) {
  const sum = {};
  const s = samples.slice().sort((a, b) => a.t - b.t);
  for (let k = 1; k < s.length; k++) {
    const a = s[k - 1], b = s[k];
    const ds = b.soc - a.soc, dt = (b.t - a.t) / 3600000;
    if (!(ds > 0) || !(dt > 0) || dt > 0.25) continue; // gaps over 15 min are unreliable
    const i = Math.max(0, Math.min(10, Math.round(((a.soc + b.soc) / 2) * 10)));
    const e = (sum[i] = sum[i] || { kwh: 0, h: 0 });
    e.kwh += ds * netKwh; e.h += dt;
  }
  return Object.entries(sum).filter(([, e]) => e.h >= 90 / 3600).map(([i, e]) => [Number(i), e.kwh / e.h]);
}

async function learnCharging(env, snap, tempC, log) {
  const kw = typeof snap.wattageW === "number" ? snap.wattageW / 1000 : null;
  let sess = await env.STATE.get("charge_session", "json");

  if (snap.charging === true) {
    sess = sess || { startedAt: snap.measuredAt, maxKw: 0, samples: [], band: tempBand(tempC), warm: detectWarm(log, snap.measuredAt) };
    let last = sess.samples[sess.samples.length - 1];
    // Webhooks carry SoC but no power. Derive battery-side power from the SoC slope between
    // two measurements (each SoC step is a rounding boundary, so the slope is accurate).
    let power = kw, derived = false;
    if (power == null) {
      if (!last) { // first point of a session without a power reading: keep it as the anchor for later slopes
        sess.samples.push({ t: snap.measuredAt, soc: snap.soc, kw: null, anchor: true });
        await kvPut(env, "charge_session", JSON.stringify(sess));
        return;
      }
      if (snap.soc <= last.soc || snap.measuredAt - last.t < 30000) return;
      // Slope from when the previous whole percent was first reported, not from the last report
      // (22 Nov, AC: 1 pp one minute after the last 30 % report gave "44 kW" on an 11 kW charger).
      let ref = last;
      for (let i = sess.samples.length - 1; i >= 0 && sess.samples[i].soc === last.soc; i--) ref = sess.samples[i];
      const net = await netCapacityKwh(env);
      power = ((snap.soc - ref.soc) * net) / ((snap.measuredAt - ref.t) / 3600000);
      const isAc = snap.chargeKind === "ac" || snap.connector === "ac" || sess.connector === "ac";
      if (!(power > 1 && power < (isAc ? 12.5 : 400))) return;
      derived = true;
    }
    if (last && last.t === snap.measuredAt && last.derived && !derived) {
      sess.samples.pop(); // a real power reading replaces the derived one for the same measurement
      last = sess.samples[sess.samples.length - 1];
    }
    if (last && last.t >= snap.measuredAt) return;
    const sample = { t: snap.measuredAt, soc: snap.soc, kw: Math.round(power * 10) / 10 };
    if (derived) sample.derived = true;
    const kwUsed = power;
    if (typeof snap.energyAddedKwh === "number") sample.kwh = snap.energyAddedKwh;
    sess.samples.push(sample);
    sess.maxKw = Math.max(sess.maxKw, kwUsed);
    if (snap.connector && snap.connector !== "invalid") {
      sess.connector = snap.connector;
      const seen = (await env.STATE.get("connectors_seen", "json")) || {};
      seen[snap.connector] = (seen[snap.connector] || 0) + 1;
      await kvPut(env, "connectors_seen", JSON.stringify(seen));
    }
    await kvPut(env, "charge_session", JSON.stringify(sess));
    return;
  }
  if (snap.charging === false && sess) { // session ended
    await env.STATE.delete("charge_session");
    await checkCapacity(env, sess);
    const kind = classifyCharge(sess.connector, sess.maxKw * 1000);
    if (kind !== "dc" || sess.samples.length < 3) return; // AC or too short to learn a curve from
    const warm = sess.warm === true;
    const key = `learn_charge_${sess.band}${warm ? "_w" : ""}`; // legacy key without suffix = cold battery
    const data = (await env.STATE.get(key, "json")) || { bins: Array.from({ length: 11 }, () => []), sessions: 0 };
    for (const [i, kwAvg] of sessionDecileKw(sess.samples, await netCapacityKwh(env))) {
      data.bins[i].push(Math.round(kwAvg * 10) / 10); // one value per session and decile
      if (data.bins[i].length > 10) data.bins[i].shift();
    }
    data.sessions = (data.sessions || 0) + 1;
    data.updated = Date.now();
    await kvPut(env, key, JSON.stringify(data));
    const idx = (await env.STATE.get("charge_bands_index", "json")) || null;
    if (Array.isArray(idx) && !idx.includes(key)) await kvPut(env, "charge_bands_index", JSON.stringify([...idx, key]));
  }
}

// AC or DC? Smartcar's connector names are only known once we have seen a session,
// so the raw values are logged (/learn -> connectorsSeen). Rule: a connector that
// clearly says AC wins; otherwise DC means "DC connector AND more than AC can deliver";
// without a usable connector value, power alone decides (> 12 kW is DC).
function classifyCharge(connector, wattageW) {
  const c = String(connector || "").toLowerCase();
  const kw = typeof wattageW === "number" ? wattageW / 1000 : null;
  const dcName = /ccs|chademo|combo|dc|supercharger|gbt/.test(c);
  const acName = /type ?2|type ?1|j1772|mennekes|schuko|\bac\b/.test(c) && !dcName;
  if (acName) return "ac";
  if (kw == null) return dcName ? "dc" : null;
  return kw >= DC_MIN_KW ? "dc" : "ac";
}

// Sanity check of the battery size: energy the car says it added / SoC gained.
// Logged only (never applied): it may be measured at the charger, i.e. include losses.
async function checkCapacity(env, sess) {
  const withE = sess.samples.filter((x) => typeof x.kwh === "number");
  if (withE.length < 2) return;
  const a = withE[0], b = withE[withE.length - 1];
  const dSoc = b.soc - a.soc, dE = b.kwh - a.kwh;
  if (dSoc < 0.10 || dE < 3) return;
  const list = (await env.STATE.get("capacity_checks", "json")) || [];
  list.push({ at: b.t, kind: classifyCharge(sess.connector, sess.maxKw * 1000), dSocPct: Math.round(dSoc * 100),
    energyKwh: Math.round(dE * 10) / 10, impliedKwh: Math.round((dE / dSoc) * 10) / 10 });
  await kvPut(env, "capacity_checks", JSON.stringify(list.slice(-20)));
}

function percentile(arr, p) {
  const a = [...arr].sort((x, y) => x - y);
  return a[Math.min(a.length - 1, Math.floor(p * a.length))];
}

// Every learned DC curve, for the app's chart: one entry per temperature band and battery state.
// The key list is kept in "charge_bands_index" so /status never needs a (rate-limited) KV list.
async function allChargeCurves(env) {
  let idx = await kvJsonCached(env, "charge_bands_index", 300);
  if (!Array.isArray(idx)) {
    const list = await env.STATE.list({ prefix: "learn_charge_" });
    idx = list.keys.map((k) => k.name);
    await kvPut(env, "charge_bands_index", JSON.stringify(idx));
  }
  const datas = await Promise.all(idx.map((k) => kvJsonCached(env, k, 300)));
  const out = [];
  idx.forEach((key, i) => {
    const d = datas[i];
    if (!d || !Array.isArray(d.bins)) return;
    const rest = key.replace("learn_charge_", "");
    const warm = rest.endsWith("_w");
    const band = Number(rest.replace(/_w$/, ""));
    if (!isFinite(band)) return;
    const curveKw = d.bins.map((v) => (v.length ? Math.round(percentile(v, 0.8) * 10) / 10 : null));
    if (!curveKw.some((x) => x != null)) return;
    out.push({ band, warm, sessions: d.sessions || 0, updated: d.updated || null, curveKw });
  });
  return out.sort((a, b) => a.band - b.band || Number(a.warm) - Number(b.warm));
}

async function learnedChargeCurve(env, tempC, warm) {
  const base = `learn_charge_${tempBand(tempC)}`;
  const curveOf = (d) => {
    if (!d) return null;
    const curve = d.bins.map((v) => (v.length ? Math.round(percentile(v, 0.8) * 10) / 10 : null));
    return curve.filter((x) => x != null).length >= 3 ? { curveKw: curve, sessions: d.sessions || 0 } : null;
  };
  // A recently driven (warm) battery uses its own curve when there is one, else the cold curve (the safe side).
  if (warm) { const w = curveOf(await kvJsonCached(env, `${base}_w`)); if (w) return { ...w, warm: true }; }
  const own = curveOf(await kvJsonCached(env, base));
  if (own) return own;
  // Nothing learned in this 5 C band: borrow the nearest band (+-5, then +-10 C) rather than fall
  // back to the generic curve. Same warm/cold preference.
  const band = Number(tempBand(tempC));
  if (!isFinite(band)) return null;
  for (const d of [5, -5, 10, -10]) {
    const nb = `learn_charge_${band + d}`;
    if (warm) { const w = curveOf(await kvJsonCached(env, `${nb}_w`)); if (w) return { ...w, warm: true, borrowedBand: band + d }; }
    const c = curveOf(await kvJsonCached(env, nb));
    if (c) return { ...c, borrowedBand: band + d };
  }
  return null;
}

// The CarPlay end of a trip, kept in a key of its own ({ start, at }). trip_current is rewritten on
// every measurement, and with KV's eventual consistency a measurement handled from a stale copy
// wrote the trip back without its endAt (29 Nov: four drives with 10-23 min stops became one
// 72-min trip). Nothing but the /drive events writes this key, so the end cannot be lost.
async function withEndMark(env, trip, cached) {
  if (!trip || trip.endAt) return trip;
  const mark = cached ? await kvJsonCached(env, "trip_end_mark", 30) : await env.STATE.get("trip_end_mark", "json");
  if (mark && mark.start === trip.start.t && mark.at > trip.start.t) trip.endAt = mark.at;
  return trip;
}

async function cronTick(env) {
  // A trip ends 30 min after the last movement even if the sleeping car sends nothing more.
  const open = await withEndMark(env, await env.STATE.get("trip_current", "json"));
  if (open && open.endAt && Date.now() - open.endAt >= 15 * 60 * 1000) await finishTrip(env, open, open.lastDriving);
  else if (open && !open.endAt && Date.now() - open.lastMoveT >= TRIP_END_IDLE_MS + 60 * 1000) await finishTrip(env, open, open.lastDriving);
  const snap = await env.STATE.get("snapshot", "json");
  if (!snap || snap.charging !== true) return;
  const lastPoll = Number((await env.STATE.get("last_poll_at")) || 0);
  // Unknown wattage at charging start counts as possibly DC, so the first minutes of a
  // fast charge are sampled. Only a known low power (AC) slows polling to ~30 min.
  const knownAc = snap.wattageW != null && snap.wattageW / 1000 < DC_MIN_KW;
  // DC/unknown: every ~2 min (cron runs each minute; identical measurements cost no KV writes). AC: every ~30 min.
  if (Date.now() - lastPoll < (knownAc ? 28 : 1.9) * 60 * 1000) return;
  await pollSafely(env);
}

// ---------- Trip log + calibration ----------
//
// Every drive becomes a trip record: km, SoC used, average outdoor temperature, km per Maps
// speed bin (from ~2-min odometer windows), time driven, and whether it was a cold start. For
// each trip the PURE physics model (same bins + heating power Maps gets) predicts the energy;
// actual / predicted per temperature is the calibration that replaces both the car's own
// estimate and the fixed safety margin. Energy-weighted (sum/sum) so short, coarse trips
// (SoC reports whole percent = 0.77 kWh) cannot dominate.

// VW reports the odometer only about every 20 min while driving (SoC every 2-3 min), so a trip
// ends after 30 min without odometer movement AND without SoC falling (or when charging starts).
const TRIP_END_IDLE_MS = 30 * 60 * 1000;
const WINDOW_MAX_MS = 45 * 60 * 1000; // odometer windows up to this long are still classified by speed
const TRIP_MIN_KM = 5;
const r1 = (x) => Math.round(x * 10) / 10;

function physicsParts(tempC) {
  const T = typeof tempC === "number" ? tempC : 8;
  const learned = learnedAuxKw(T);
  return {
    trac: BIN_KMH.map(physicsKwhPer100),
    kt: Math.min(1.3, Math.max(1, 1 + 0.012 * (15 - T))),
    auxKw: learned ?? Math.min(3, Math.max(0.4, 0.4 + 0.08 * (15 - T))),
    auxLearned: learned != null,
  };
}

// ---------- Measured heating (OBD) ----------
// The phone reads the car's HV auxiliary power (heating, climate, 12 V; OBDb 76:0364) during a
// drive and sends per-drive aggregates (/obd). Trips with it learn the heating power per 5 C
// band, which then replaces the fixed temperature formula -- for Maps (auxPowerW) and for the
// prediction of trips without a measurement. Set from the trip list before each use.
let AUX_BANDS = {};
const AUX_MIN_H = 1;      // hours of steady heating in a band before it is trusted
const AUX_WARM_MIN_H = 0.4; // hours of warm-up phases (cold starts) before the boost is learned
function learnAux(trips) {
  const bands = {};
  for (const t of trips || []) {
    const o = t.obd;
    if (!o || typeof t.tempC !== "number" || !(o.auxH > 0) || typeof o.auxKwh !== "number") continue;
    const x = (bands[tempBand(t.tempC)] ||= { kwh: 0, h: 0, warmKwh: 0, warmH: 0 });
    const wH = o.warmH > 0 ? o.warmH : 0, wK = wH > 0 ? (o.warmKwh || 0) : 0;
    if (o.auxH - wH > 0) { x.kwh += o.auxKwh - wK; x.h += o.auxH - wH; }
    if (t.cold && wH > 0) { x.warmKwh += wK; x.warmH += wH; }
  }
  AUX_BANDS = bands;
  return bands;
}
// Learned steady heating (kW) at tempC: its own band, else the two nearest bands within 10 C
// blended, else null (the formula applies).
function learnedAuxKw(T) {
  const ok = Object.entries(AUX_BANDS).filter(([, b]) => b.h >= AUX_MIN_H).map(([k, b]) => ({ c: Number(k) + 2.5, kw: b.kwh / b.h }));
  if (!ok.length) return null;
  const own = AUX_BANDS[tempBand(T)];
  const clamp = (kw) => Math.min(8, Math.max(0.2, kw));
  if (own && own.h >= AUX_MIN_H) return clamp(own.kwh / own.h);
  const below = ok.filter((b) => b.c <= T && T - b.c <= 10).sort((a, b) => b.c - a.c)[0];
  const above = ok.filter((b) => b.c >= T && b.c - T <= 10).sort((a, b) => a.c - b.c)[0];
  if (below && above) return clamp(below.kw + ((T - below.c) / (above.c - below.c)) * (above.kw - below.kw));
  const near = below || above;
  return near ? clamp(near.kw) : null;
}
// Learned extra power during the first 15 min of a cold start, or null.
function learnedBoostKw(T) {
  const b = AUX_BANDS[tempBand(T)];
  if (!b || b.warmH < AUX_WARM_MIN_H || !(b.h >= AUX_MIN_H)) return null;
  return Math.min(4, Math.max(0, b.warmKwh / b.warmH - b.kwh / b.h));
}
const speedBin = (kmh) => Math.max(0, Math.min(9, Math.floor(kmh / 20)));

// Cold start: after >= 1 h parked the cabin (and battery) are warmed up during the first ~15 min,
// on top of the steady heating. ~100 W per degree below 15 C, 0.5-2.5 kW.
const COLD_PARK_H = 1;
const WARMUP_H = 0.25;
// Trip length over which the remaining warm-up energy is spread for Maps (see buildModel).
const COLD_SPREAD_H = 1;
function coldBoostKw(tempC) {
  const T = typeof tempC === "number" ? tempC : 8;
  return learnedBoostKw(T) ?? Math.min(2.5, Math.max(0.5, 0.1 * (15 - T)));
}
const isColdStart = (parkedH) => parkedH == null || parkedH >= COLD_PARK_H;

function predictTripKwh(binKm, hours, tempC, coldStart) {
  const p = physicsParts(tempC);
  return binKm.reduce((a, km, i) => a + (km * p.trac[i] * p.kt) / 100, 0) + p.auxKw * hours
    + (coldStart ? coldBoostKw(tempC) * Math.min(hours, WARMUP_H) : 0);
}

// The car reports nothing while asleep, so a trip's start is found by walking back from the first
// odometer change through the measurements just before it while SoC was already falling (VW
// updates SoC every 2-3 min but the odometer only every ~20 min). A gap of more than 30 min, a
// charge or the previous trip's end stops the walk.
function tripStartFrom(log, prevEntry, afterT) {
  const entries = (log || []).slice(0, -1).filter((e) => typeof e.odo === "number" && e.t > afterT && e.t <= prevEntry.t);
  let start = prevEntry;
  for (let i = entries.length - 1; i >= 0; i--) {
    const e = entries[i];
    if (e.t >= start.t) continue;
    if (start.t - e.t > TRIP_END_IDLE_MS || e.ch === true || e.soc <= start.soc || e.odo !== prevEntry.odo) break; // only while SoC was really falling
    start = e;
  }
  return { t: start.t, soc: start.soc, odo: start.odo };
}

const CARPLAY_GRACE_MS = 3 * 60 * 1000;

async function trackTrip(env, snap, prevEntry, tempC, log) {
  if (typeof snap.odometerKm !== "number") return;
  let trip = await withEndMark(env, await env.STATE.get("trip_current", "json"));
  const now = { t: snap.measuredAt, soc: snap.soc, odo: snap.odometerKm };
  // CarPlay disconnected (Shortcuts "Slut kørsel"): the first measurement after that is the
  // trip's final state (VW reports SoC/odometer a minute or two after parking).
  if (trip && trip.endAt && now.t >= trip.endAt) {
    const soon = now.t - trip.endAt <= 15 * 60 * 1000 && now.odo >= trip.last.odo;
    const fresh = soon && snap.charging !== true;
    // Plugged in right at the destination: the first report is already "charging", but its
    // odometer and (not yet risen) SoC are still the trip's end. 30 Nov: this report was
    // discarded and the trip ended on an 8-min-old value (28 instead of 49 km, 41 instead of 39 %).
    const pluggedIn = soon && snap.charging === true && now.soc <= trip.lastDriving.soc + 0.005;
    await finishTrip(env, trip, fresh ? now
      : pluggedIn ? { t: trip.endAt, soc: Math.min(now.soc, trip.lastDriving.soc), odo: now.odo } : trip.lastDriving);
    return;
  }
  // First close a trip whose last movement is long ago: the car slept in between, and this
  // measurement belongs to whatever happens next, not to the old trip.
  if (trip && !trip.endAt && now.t - trip.lastMoveT >= TRIP_END_IDLE_MS) {
    await finishTrip(env, trip, trip.lastDriving);
    trip = null;
  }
  if (!trip) {
    if (snap.charging === true || !prevEntry || typeof prevEntry.odo !== "number" || now.odo - prevEntry.odo < 0.5) return;
    const lastEnd = await env.STATE.get("trip_last_end", "json");
    // The car stood still between the previous measurement and this one (3 Dec: 05:24 -> 07:13).
    // Walking back from there took in the SoC used by preconditioning while parked (44 -> 41 %)
    // and started the trip at 05:01. Start just before this measurement instead (~40 km/h).
    const start = now.t - prevEntry.t > TRIP_END_IDLE_MS
      ? { t: Math.max(prevEntry.t, now.t - ((now.odo - prevEntry.odo) / 40) * 3600e3), soc: prevEntry.soc, odo: prevEntry.odo }
      : tripStartFrom(log, prevEntry, lastEnd ? lastEnd.t : 0);
    trip = { start, last: start, lastMoveT: start.t, lastOdoT: start.t, lastDriving: start, binKm: Array(10).fill(0), unbinnedKm: 0,
      driveMs: 0, tempSum: 0, tempN: 0, parkedH: lastEnd ? r1((start.t - lastEnd.t) / 3600000) : null };
  }
  // Same timestamp but a newer odometer (two reports of one moment) still counts as movement.
  if (now.t < trip.last.t || (now.t === trip.last.t && now.odo <= trip.last.odo)) return;
  const dKm = now.odo - trip.last.odo, dt = now.t - trip.last.t;
  if (snap.charging === true) return finishTrip(env, trip, trip.lastDriving); // charging ends the trip
  if (dKm > 0 || now.soc < trip.last.soc - 0.005) trip.lastMoveT = now.t; // odometer or SoC still moving
  if (dKm > 0) {
    // Speed = km since the previous odometer CHANGE / time since then (SoC reports in between
    // carry the same odometer value and must not shrink the window).
    const odoMs = now.t - (trip.lastOdoT ?? trip.last.t);
    trip.lastOdoT = now.t;
    if (odoMs <= WINDOW_MAX_MS) {
      // The odometer reports whole km: a 2-min window at 110 km/h reads 3 or 4 km (90 or 120 km/h),
      // which overstates air drag. Pool windows until >= 5 km or >= 8 min before classifying.
      trip.pend = trip.pend || { km: 0, ms: 0 };
      trip.pend.km += dKm; trip.pend.ms += odoMs;
      if ((trip.pend.km >= 5 && trip.pend.ms >= 2 * 60 * 1000) || trip.pend.ms >= 8 * 60 * 1000) flushPend(trip);
    } else trip.unbinnedKm += dKm; // a long gap: speed unknown, spread later like the rest of the trip
    if (typeof tempC === "number") { trip.tempSum += tempC; trip.tempN++; }
  }
  if (dt <= WINDOW_MAX_MS) trip.driveMs += dt; // includes stops at lights: heating runs then too
  trip.last = now;
  if (trip.lastMoveT === now.t) trip.lastDriving = now; // the trip's end = last moment anything moved
  await kvPut(env, "trip_current", JSON.stringify(trip));
}

function flushPend(trip, final) {
  if (!trip.pend || !(trip.pend.km > 0)) return;
  if (!(trip.pend.ms > 0)) { if (final) { trip.unbinnedKm += trip.pend.km; trip.pend = { km: 0, ms: 0 }; } return; } // no time yet: wait
  trip.binKm[speedBin(trip.pend.km / (trip.pend.ms / 3600000))] += trip.pend.km;
  trip.pend = { km: 0, ms: 0 };
}

// `fresh` (retry only): data just posted by the phone, newer than what KV may still return.
async function finishTrip(env, trip, end, fresh = null) {
  if (!fresh) {
    flushPend(trip, true);
    try { await env.STATE.delete("trip_current"); } catch { /* best effort */ }
    // Kept briefly so a CarPlay blip (end + start within a few minutes) can reopen the same trip.
    await kvPut(env, "trip_last_closed", JSON.stringify({ trip, closedAt: Date.now() }));
    await kvPut(env, "trip_last_end", JSON.stringify({ t: end.t }));
  }
  const gpsSegs = fresh?.segs ?? (await env.STATE.get("gps_segments", "json"));
  let km = end.odo - trip.start.odo;
  const dSoc = trip.start.soc - end.soc;
  // VW's odometer can lag far behind (22 Nov: 10 km reported only after the trip ended). If the
  // battery clearly dropped, take the distance from the iPhone's GPS segments for the same time.
  let odoTo = end.odo;
  // SoC comes in whole percent: 0.16 - 0.14 is 0.0199999… in floating point, so allow for that.
  if (km < TRIP_MIN_KM && dSoc >= 0.015) {
    const g = gpsFor({ start: trip.start.t, end: end.t, km: 0 }, gpsSegs);
    if (g && g.km >= TRIP_MIN_KM) { km = r1(g.km); odoTo = trip.start.odo + km; }
    // The phone's GPS segment is often posted (or visible in KV) only after the trip was closed
    // (29 Nov: 6.3 km dropped). Keep the trip so the next GPS post can finish it.
    else if (!fresh) await kvPut(env, "trip_dropped", JSON.stringify({ trip, end, at: Date.now() }));
  }
  // No whole percent used: the odometer catching up after the trip (3 Dec), not a drive of its own.
  if (km < TRIP_MIN_KM || dSoc < 0.005) return null;
  // Safety net for a lagging odometer on longer trips too: GPS for the same time clearly longer.
  {
    const g = gpsFor({ start: trip.start.t, end: end.t, km: 0 }, gpsSegs);
    if (g && g.km > km * 1.2 + 2) { km = r1(g.km); odoTo = trip.start.odo + km; }
  }
  const binKm = trip.binKm.slice();
  const binned = binKm.reduce((a, b) => a + b, 0);
  // Time on the road = start .. last movement (heating runs the whole time, also at lights).
  let hours = (end.t - trip.start.t) / 3600000;
  if (trip.unbinnedKm > 0) {
    if (binned > 0) for (let i = 0; i < 10; i++) binKm[i] += (trip.unbinnedKm * binKm[i]) / binned;
    else binKm[speedBin(hours > 0 ? km / hours : 60)] += trip.unbinnedKm;
  }
  if (!(hours > 0.05)) hours = km / 60;
  const tempC = trip.tempN ? trip.tempSum / trip.tempN : null;
  const kwh = dSoc * (await netCapacityKwh(env));
  const trips = (await env.STATE.get("trips", "json")) || [];
  learnAux(trips);
  const coldStart = isColdStart(trip.parkedH);
  const predicted = predictTripKwh(binKm, hours, tempC, coldStart);
  const rec = {
    start: trip.start.t, end: end.t, km: r1(km), socFrom: trip.start.soc, socTo: end.soc,
    kwh: r1(kwh), kwhPer100: r1((kwh / km) * 100), tempC: tempC == null ? null : r1(tempC),
    avgKmh: Math.round(km / hours), binKm: binKm.map(r1),
    predictedKwh: r1(predicted), predictedPer100: r1((predicted / km) * 100), ratio: Math.round((kwh / predicted) * 100) / 100,
    cold: coldStart, parkedH: trip.parkedH, odoFrom: trip.start.odo, odoTo, hours: Math.round(hours * 1000) / 1000,
  };
  applyGps(rec, gpsSegs);
  applyObd(rec, fresh?.drives ?? (await env.STATE.get("obd_drives", "json")));
  // What Maps was actually given for this trip: the physics prediction times the calibration
  // in force when the trip started (from the trips before it).
  const bandsBefore = await getBands(env, trips);
  rec.mapsFactor = bandCalibration(bandsBefore, trips, rec.tempC)?.factor ?? 1;
  // The same trip can be finished twice (KV is eventually consistent across isolates, so a stale
  // trip_current may be seen once more). Keep one record per start: the longer one.
  const dup = trips.findIndex((x) => x.start === rec.start);
  if (dup >= 0) {
    if (rec.km >= trips[dup].km) trips[dup] = { ...rec, mapsFactor: trips[dup].mapsFactor ?? rec.mapsFactor };
  } else trips.push(rec);
  await kvPut(env, "trips", JSON.stringify(trips.slice(-100)));
  await recordBand(env, trips, bandsBefore);
  return trips;
}

// A trip dropped for lack of distance gets a second chance once its GPS segment has arrived.
async function retryDroppedTrip(env, segs, drives) {
  const d = await env.STATE.get("trip_dropped", "json");
  if (!d || !d.trip || !d.end) return null;
  if (Date.now() - d.at > 6 * 3600 * 1000) { await env.STATE.delete("trip_dropped"); return null; }
  const g = gpsFor({ start: d.trip.start.t, end: d.end.t, km: 0 }, segs);
  if (!g || g.km < TRIP_MIN_KM) return null;
  await env.STATE.delete("trip_dropped");
  return finishTrip(env, d.trip, d.end, { segs, drives });
}

async function lateOdometer(env, snap, prevEntry) {
  if (typeof snap.odometerKm !== "number" || !prevEntry || typeof prevEntry.odo !== "number" || snap.odometerKm <= prevEntry.odo) return false;
  if (await env.STATE.get("trip_current")) return false; // a trip is running: it gets the km normally
  const trips = (await env.STATE.get("trips", "json")) || [];
  learnAux(trips);
  const last = trips[trips.length - 1];
  if (!last || typeof last.odoTo !== "number" || snap.odometerKm <= last.odoTo) return false;
  const after = snap.measuredAt - last.end;
  if (after < 0 || after > 30 * 60 * 1000) return false;
  // Not driven since: the battery has not dropped further (or it is charging).
  if (snap.charging !== true && snap.soc < last.socTo - 0.01) return false;
  const extra = snap.odometerKm - last.odoTo;
  if (extra > last.km * 3 + 20) return false; // implausible: leave it
  const km = last.km + extra;
  const f = km / last.km;
  const binKm = (last.binKm || []).map((k) => k * f);
  const hours = (last.end - last.start) / 3600000;
  const predicted = binKm.length === 10 ? predictTripKwh(binKm, hours, last.tempC, last.cold) : last.predictedKwh * f;
  Object.assign(last, {
    km: r1(km), odoTo: snap.odometerKm, binKm: binKm.map(r1), kwhPer100: r1((last.kwh / km) * 100),
    avgKmh: hours > 0 ? Math.round(km / hours) : last.avgKmh,
    predictedKwh: r1(predicted), predictedPer100: r1((predicted / km) * 100),
    ratio: Math.round((last.kwh / predicted) * 100) / 100, lateOdoKm: r1(extra),
  });
  if (last.obd) applyObd(last, await env.STATE.get("obd_drives", "json"));
  await kvPut(env, "trips", JSON.stringify(trips));
  await recordBand(env, trips, await getBands(env, trips));
  return true;
}

// ---------- Temperature bands: long-term memory of the trip calibration ----------
// Each 5 C band (same bands as the charge curves: "0" = 0..5 C) keeps its own last BAND_KEEP
// counted trips, so winter is still known in spring after the trip list (100) has moved on.
// Maps gets the factor of today's band; with too little data the two nearest bands are blended.
const BAND_KEEP = 15;
const BAND_MIN_KM = 40;

// Calibration works in SoC space: energy = SoC drop x capacity, as Maps computes the arrival SoC.
// The dongle's energy counter reads 15-20 % lower than that (30 Nov - 2 Dec: 12.1 vs 13.9 kWh);
// calibrating on it pulled the factor towards 1.0 while Maps' arrival was right with ~1.16.
const socKwh = (x) => (typeof x.kwhSoc === "number" ? x.kwhSoc : x.kwh);
const calRatio = (x) => (x.predictedKwh > 0 ? socKwh(x) / x.predictedKwh : 0);
// Since the iPhone records the speed profile, a trip without it (phone not in the car or the app
// not running, 1 Dec) has only the odometer's coarse bins: its prediction is too low. Leave it out.
const GPS_SINCE = Date.UTC(2026, 10, 23);

function tripCounts(x) {
  const r = calRatio(x);
  return x.km >= 20 && x.predictedKwh > 0 && r > 0.5 && r < 2.5 && typeof x.tempC === "number"
    && (x.source === "gps" || x.start < GPS_SINCE);
}

// Insert or replace (by start time) one trip; a trip only ever sits in one band.
function upsertBand(bands, x) {
  for (const k of Object.keys(bands)) bands[k] = bands[k].filter((e) => e.s !== x.start);
  if (!tripCounts(x)) return;
  const b = tempBand(x.tempC);
  const list = (bands[b] ||= []);
  list.push({ s: x.start, km: r1(x.km), kwh: r1(socKwh(x)), pred: r1(x.predictedKwh) });
  list.sort((a, c) => a.s - c.s);
  bands[b] = list.slice(-BAND_KEEP);
}

function bandsFromTrips(trips) {
  const bands = {};
  for (const x of joinShortStops(trips)) upsertBand(bands, x);
  return bands;
}

// Stored bands, or (first time) rebuilt from the trip list.
async function getBands(env, trips) {
  return (await env.STATE.get("temp_bands", "json")) || bandsFromTrips(trips);
}

// After a trip was added or changed: (re)place the newest trip (joined across a short stop).
async function recordBand(env, trips, bands) {
  const last = joinShortStops(trips.slice(-6)).at(-1);
  if (last) upsertBand(bands, last);
  await kvPut(env, "temp_bands", JSON.stringify(bands));
}

function bandSummary(bands) {
  const out = {};
  for (const [b, list] of Object.entries(bands || {})) {
    const km = list.reduce((a, e) => a + e.km, 0), kwh = list.reduce((a, e) => a + e.kwh, 0), pred = list.reduce((a, e) => a + e.pred, 0);
    if (pred > 0) out[b] = { km: Math.round(km), n: list.length, factor: Math.round((kwh / pred) * 100) / 100 };
  }
  return out;
}

function bandCalibration(bands, trips, tempC) {
  const all = () => { const a = tripCalibration(trips, null); return a ? { ...a, scope: "all" } : null; };
  if (typeof tempC !== "number") return all();
  const sum = bandSummary(bands);
  const own = sum[tempBand(tempC)];
  if (own && own.km >= BAND_MIN_KM) return { ...own, scope: "band", band: Number(tempBand(tempC)) };
  const centre = (b) => b + 2.5;
  const usable = Object.keys(sum).filter((k) => sum[k].km >= BAND_MIN_KM).map(Number);
  const below = usable.filter((b) => centre(b) <= tempC && tempC - centre(b) <= 10).sort((a, b) => b - a)[0];
  const above = usable.filter((b) => centre(b) >= tempC && centre(b) - tempC <= 10).sort((a, b) => a - b)[0];
  if (below != null && above != null && below !== above) {
    const w = (tempC - centre(below)) / (centre(above) - centre(below));
    const f = sum[below].factor * (1 - w) + sum[above].factor * w;
    return { factor: Math.round(f * 100) / 100, km: sum[below].km + sum[above].km, n: sum[below].n + sum[above].n, scope: "blend", bands: [below, above] };
  }
  const one = below ?? above;
  if (one != null) return { ...sum[one], scope: "nearby", band: one };
  return all();
}

// ---------- iPhone GPS aggregates (no positions: seconds/km per speed bin, metres up/down) ----------
const ALT_GAIN_WH_PER_M = 7.5;  // id3.json vehicle_altitude_gain_consumption_wh_per_m (what Maps uses)
const ALT_LOSS_WH_PER_M = 5.5;  // ... _loss_ (recovered)

function gpsFor(trip, segs) {
  // A segment belongs to the trip when most of it lies within the trip (+-5 min). A looser
  // window (+-10 min around the trip) gave a 4-min trip the 45 km drive that ended just before
  // it (3 Dec: a phantom 46.9 km trip with 0 % used).
  const lo = trip.start - 5 * 60 * 1000, hi = trip.end + 5 * 60 * 1000;
  const inside = (g) => Math.max(0, Math.min(g.end, hi) - Math.max(g.start, lo)) >= 0.5 * Math.max(1, g.end - g.start);
  const hit = (segs || []).filter(inside);
  if (!hit.length) return null;
  const g = { binSec: Array(10).fill(0), binKm: Array(10).fill(0), gainM: 0, lossM: 0 };
  for (const x of hit) {
    for (let i = 0; i < 10; i++) { g.binSec[i] += x.binSec[i] || 0; g.binKm[i] += x.binKm[i] || 0; }
    g.gainM += x.gainM || 0; g.lossM += x.lossM || 0;
  }
  g.km = g.binKm.reduce((a, b) => a + b, 0);
  return g.km >= 0.7 * trip.km ? g : null; // GPS must cover most of the trip
}

// Re-predict a trip from the GPS speed profile + elevation (mutates `rec`). True when applied.
function applyGps(rec, segs) {
  const g = gpsFor(rec, segs);
  if (!g) return false;
  // The phone's segment often arrives after the trip was closed on a lagging odometer
  // (3 Dec: 34 km by odometer, 45 km driven): the GPS distance wins when clearly longer.
  const lagging = g.km > rec.km * 1.2 + 2;
  if (rec.source === "gps" && !lagging) return false;
  if (lagging) {
    rec.km = r1(g.km);
    if (typeof rec.odoFrom === "number") rec.odoTo = r1(rec.odoFrom + rec.km);
    rec.kwhPer100 = r1((rec.kwh / rec.km) * 100);
  }
  const scale = rec.km / g.km; // the odometer is the distance truth; GPS gives the shape
  const binKm = g.binKm.map((k) => k * scale);
  const hours = g.binSec.reduce((a, b) => a + b, 0) / 3600;
  const p = physicsParts(rec.tempC);
  const elevKwh = (g.gainM * ALT_GAIN_WH_PER_M - g.lossM * ALT_LOSS_WH_PER_M) / 1000;
  const predicted = binKm.reduce((a, km, i) => a + (km * p.trac[i] * p.kt) / 100, 0) + p.auxKw * hours + elevKwh
    + (rec.cold ? coldBoostKw(rec.tempC) * Math.min(hours, WARMUP_H) : 0);
  if (!(predicted > 0)) return false;
  Object.assign(rec, {
    source: "gps", binKm: binKm.map(r1), gainM: Math.round(g.gainM), lossM: Math.round(g.lossM), hours: Math.round(hours * 1000) / 1000,
    avgKmh: Math.round(rec.km / hours),
    predictedKwh: r1(predicted), predictedPer100: r1((predicted / rec.km) * 100),
    ratio: Math.round((rec.kwh / predicted) * 100) / 100,
  });
  return true;
}

async function gpsEndpoint(request, env) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });
  const segs = (await env.STATE.get("gps_segments", "json")) || [];
  if (request.method === "POST") {
    let body;
    try { body = await request.json(); } catch { return new Response("bad json", { status: 400 }); }
    const num = (x) => (typeof x === "number" && isFinite(x) ? x : 0);
    for (const x of (body.segments || []).slice(0, 50)) {
      if (!Array.isArray(x.binSec) || !Array.isArray(x.binKm) || x.binSec.length !== 10 || x.binKm.length !== 10) continue;
      const seg = { start: num(x.start), end: num(x.end), binSec: x.binSec.map(num), binKm: x.binKm.map(num), gainM: num(x.gainM), lossM: num(x.lossM) };
      if (!(seg.end > seg.start) || segs.some((y) => y.start === seg.start)) continue;
      segs.push(seg);
    }
    segs.sort((a, b) => a.start - b.start);
    await kvPut(env, "gps_segments", JSON.stringify(segs.slice(-200)));
    const drives = await env.STATE.get("obd_drives", "json");
    const retried = await retryDroppedTrip(env, segs, drives);
    // Trips that already ended get their prediction redone from GPS.
    const trips = retried || (await env.STATE.get("trips", "json")) || [];
    learnAux(trips);
    let changed = 0;
    for (const t of trips.slice(-20)) if (applyGps(t, segs)) { applyObd(t, drives); changed++; }
    if (changed) await kvPut(env, "trips", JSON.stringify(trips));
    return new Response(JSON.stringify({ ok: true, stored: segs.length, tripsUpdated: changed }), { headers: { "content-type": "application/json" } });
  }
  return new Response(JSON.stringify({ segments: segs.slice(-20) }), { headers: { "content-type": "application/json" } });
}

// OBD aggregates of the drive that covers this trip (>= 60 % of its time), or null.
function obdFor(rec, drives) {
  const len = rec.end - rec.start;
  if (!(len > 0)) return null;
  let best = null, bestOv = 0;
  for (const d of drives || []) {
    const ov = Math.min(rec.end, d.end) - Math.max(rec.start, d.start);
    if (ov > bestOv) { bestOv = ov; best = d; }
  }
  return best && bestOv >= 0.6 * len ? best : null;
}

// Trip energy and heating from the car itself (mutates `rec`, idempotent). The energy comes from
// the battery's own kWh reading (OBDb 710:2AB8, 25 Wh steps) instead of whole-percent SoC; the
// prediction uses the heating actually measured on this trip, so the trip's ratio calibrates the
// driving part alone.
function applyObd(rec, drives) {
  const d = obdFor(rec, drives);
  if (!d) return false;
  const hours = rec.hours > 0 ? rec.hours : (rec.end - rec.start) / 3600000;
  // The car's own odometer read by the dongle during the drive (first read <= 30 s after the
  // start, then every 2 min). VW's odometer reaches the Worker up to 20 min late (3 Dec: 34 km
  // for a 45 km trip), so this is the distance when the drive and the trip are the same.
  const both = Math.min(rec.end, d.end) - Math.max(rec.start, d.start);
  if (typeof d.odoFrom === "number" && typeof d.odoTo === "number" && d.odoTo > d.odoFrom
      && both >= 0.8 * (rec.end - rec.start) && both >= 0.8 * (d.end - d.start)) {
    const dk = d.odoTo - d.odoFrom;
    // The dongle misses the last minute or two (<= ~2 km): only replace a clearly wrong distance.
    if (dk >= TRIP_MIN_KM && (rec.km < dk - 1 || (rec.km > dk + 3 && rec.source !== "gps"))) {
      const f = dk / rec.km;
      if (Array.isArray(rec.binKm)) rec.binKm = rec.binKm.map((k) => r1(k * f));
      if (rec.predictedKwh > 0) rec.predictedKwh = r1(rec.predictedKwh * f); // redone below when heating was measured
      rec.km = dk;
      if (typeof rec.odoFrom !== "number") rec.odoFrom = d.odoFrom;
      rec.odoTo = r1(rec.odoFrom + dk);
      rec.kmSource = "obd";
    }
  }
  rec.obd = {
    auxKwh: d.auxKwh, auxH: d.auxH, warmKwh: d.warmKwh, warmH: d.warmH,
    energyKwh: d.energyKwh, energyH: d.energyH, outsideC: d.outsideC, cabinC: d.cabinC,
  };
  if (typeof rec.kwhSoc !== "number") rec.kwhSoc = rec.kwh;
  rec.kwh = rec.kwhSoc; rec.kwhSource = "soc";
  // Only when the drive's readings match this trip: a drive that spans two trips (split by a short
  // CarPlay drop) must not give each of them its whole energy.
  const f = d.energyH > 0 ? hours / d.energyH : 0;
  if (d.energyKwh > 0 && f >= 0.85 && f <= 1 / 0.6) {
    // The reads pause while standing still and start a little after CarPlay: scale the covered
    // part up to the whole trip (at most +30 %).
    const e = d.energyKwh * Math.min(1.3, Math.max(1, f));
    if (e >= 0.5 * rec.kwhSoc - 1 && e <= 2 * rec.kwhSoc + 1) { rec.kwh = r1(e); rec.kwhSource = "obd"; }
  }
  rec.kwhPer100 = r1((rec.kwh / rec.km) * 100);
  if (d.auxH > 0 && d.auxH >= 0.5 * hours && Array.isArray(rec.binKm) && rec.binKm.length === 10) {
    rec.auxKw = Math.round((d.auxKwh / d.auxH) * 100) / 100;
    const p = physicsParts(rec.tempC);
    const elev = rec.source === "gps" ? ((rec.gainM || 0) * ALT_GAIN_WH_PER_M - (rec.lossM || 0) * ALT_LOSS_WH_PER_M) / 1000 : 0;
    const predicted = rec.binKm.reduce((a, km, i) => a + (km * p.trac[i] * p.kt) / 100, 0) + elev + rec.auxKw * hours;
    if (predicted > 0) {
      rec.predictedKwh = r1(predicted);
      rec.predictedPer100 = r1((predicted / rec.km) * 100);
      rec.predictedAux = "measured";
    }
  }
  if (rec.predictedKwh > 0) rec.ratio = Math.round((rec.kwh / rec.predictedKwh) * 100) / 100;
  return true;
}

// The app's log (last 3 days). It contains GPS positions, so the phone encrypts it (AES-GCM, key
// from the status token via HKDF; "ID3L1" + nonce | ciphertext | tag) and only ciphertext is
// stored here. Only the latest upload is kept.
async function logEndpoint(request, env) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });
  if (request.method === "POST") {
    const buf = await request.arrayBuffer();
    if (buf.byteLength > 5 * 1024 * 1024) return new Response("too large", { status: 413 });
    if (new TextDecoder().decode(buf.slice(0, 5)) !== "ID3L1" || buf.byteLength < 5 + 28) return new Response("not an encrypted log", { status: 400 });
    await kvPut(env, "log_latest", buf);
    await kvPut(env, "log_meta", JSON.stringify({ at: Date.now(), bytes: buf.byteLength }));
    return new Response(JSON.stringify({ ok: true }), { headers: { "content-type": "application/json" } });
  }
  const buf = await env.STATE.get("log_latest", "arrayBuffer");
  if (!buf) return new Response("no log", { status: 404 });
  return new Response(buf, { headers: { "content-type": "application/octet-stream" } });
}

async function obdEndpoint(request, env) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });
  const drives = (await env.STATE.get("obd_drives", "json")) || [];
  if (request.method !== "POST") {
    return new Response(JSON.stringify({ drives: drives.slice(-20), auxBands: learnAux((await env.STATE.get("trips", "json")) || []) }), { headers: { "content-type": "application/json" } });
  }
  let body;
  try { body = await request.json(); } catch { return new Response("bad json", { status: 400 }); }
  const num = (x, lo, hi) => (typeof x === "number" && isFinite(x) && x >= lo && x <= hi ? x : null);
  let added = 0;
  for (const x of (body.drives || []).slice(0, 20)) {
    const d = {
      start: num(x.start, 1.5e12, 4e12), end: num(x.end, 1.5e12, 4e12),
      auxKwh: num(x.auxKwh, -5, 100) ?? 0, auxH: num(x.auxH, 0, 24) ?? 0,
      warmKwh: num(x.warmKwh, -5, 20) ?? 0, warmH: num(x.warmH, 0, 1) ?? 0,
      energyKwh: num(x.energyKwh, 0, 100), energyH: num(x.energyH, 0, 24) ?? 0,
      outsideC: num(x.outsideC, -40, 50), cabinC: num(x.cabinC, -40, 60),
      odoFrom: num(x.odoFrom, 0, 2e6), odoTo: num(x.odoTo, 0, 2e6),
    };
    if (d.start == null || d.end == null || !(d.end > d.start) || drives.some((y) => y.start === d.start)) continue;
    drives.push(d); added++;
  }
  drives.sort((a, b) => a.start - b.start);
  await kvPut(env, "obd_drives", JSON.stringify(drives.slice(-100)));
  const trips = (await env.STATE.get("trips", "json")) || [];
  learnAux(trips);
  let changed = 0;
  for (const t of trips.slice(-20)) if (applyObd(t, drives)) changed++;
  if (changed) {
    await kvPut(env, "trips", JSON.stringify(trips));
    await recordBand(env, trips, await getBands(env, trips));
  }
  return new Response(JSON.stringify({ ok: true, added, tripsUpdated: changed }), { headers: { "content-type": "application/json" } });
}

// actual/predicted for trips near this temperature (+-4 C), else over all trips; >= 40 km needed.
// Trips split by a short stop (CarPlay off/on, < 10 min) are joined for calibration: the SoC at
// the split is VW's (late, whole-percent) value, so the energy is misattributed between the parts
// (21 Nov: x1.88 then x0.55, together x1.28).
function joinShortStops(trips) {
  const out = [];
  for (const t of trips || []) {
    const p = out[out.length - 1];
    if (p && typeof t.start === "number" && typeof p.end === "number" && t.start - p.end <= 10 * 60e3 && t.start >= p.end - 60e3) {
      const km = p.km + t.km, kwh = p.kwh + t.kwh, predictedKwh = (p.predictedKwh || 0) + (t.predictedKwh || 0);
      const kwhSoc = socKwh(p) + socKwh(t);
      const source = p.source === "gps" && t.source === "gps" ? "gps" : (p.source !== "gps" ? p.source : t.source);
      const mapsKwh = typeof p.mapsKwh === "number" && typeof t.mapsKwh === "number" ? p.mapsKwh + t.mapsKwh : undefined;
      const tempC = typeof p.tempC === "number" && typeof t.tempC === "number" ? (p.tempC * p.km + t.tempC * t.km) / km : (p.tempC ?? t.tempC);
      const hours = (t.end - p.start) / 3600e3;
      out[out.length - 1] = {
        ...p, end: t.end, km, kwh, kwhSoc, source, predictedKwh, tempC, socTo: t.socTo,
        ratio: predictedKwh > 0 ? Math.round(kwh / predictedKwh * 100) / 100 : p.ratio,
        kwhPer100: Math.round(kwh / km * 1000) / 10, predictedPer100: Math.round(predictedKwh / km * 1000) / 10,
        avgKmh: hours > 0 ? Math.round(km / hours) : p.avgKmh, joined: (p.joined || 1) + 1, mapsKwh,
      };
    } else out.push(t);
  }
  return out;
}

function tripCalibration(trips, tempC) {
  // >= 20 km: SoC is reported in whole percent, so a 10 km trip (3 pp) is +-33 % uncertain.
  const ok = joinShortStops(trips).filter((x) => tripCounts({ ...x, tempC: typeof x.tempC === "number" ? x.tempC : 0 }));
  const pick = (arr) => {
    const a = arr.slice(-10);
    const km = a.reduce((s, x) => s + x.km, 0);
    if (km < 40) return null;
    const f = a.reduce((s, x) => s + socKwh(x), 0) / a.reduce((s, x) => s + x.predictedKwh, 0);
    return { factor: Math.round(f * 100) / 100, km: Math.round(km), n: a.length };
  };
  const near = typeof tempC === "number" ? pick(ok.filter((x) => typeof x.tempC === "number" && Math.abs(x.tempC - tempC) <= 4)) : null;
  if (near) return { ...near, scope: "temperature" };
  const all = pick(ok);
  return all ? { ...all, scope: "all" } : null;
}

// Shortcuts automation on CarPlay connect/disconnect (app intents "Start/Slut kørsel"): exact trip
// boundaries. The odometer-based detection stays as the fallback when no event arrives.
async function driveEndpoint(request, env) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });
  if (request.method !== "POST") {
    return new Response(JSON.stringify({ events: (await env.STATE.get("drive_events", "json")) || [] }), { headers: { "content-type": "application/json" } });
  }
  let body;
  try { body = await request.json(); } catch { return new Response("bad json", { status: 400 }); }
  const event = body.event;
  if (event !== "start" && event !== "end") return new Response("event must be start|end", { status: 400 });
  const at = typeof body.at === "number" && Math.abs(body.at - Date.now()) < 3600e3 ? body.at : Date.now();
  const events = (await env.STATE.get("drive_events", "json")) || [];
  events.push({ event, at });
  await kvPut(env, "drive_events", JSON.stringify(events.slice(-50)));

  let trip = await withEndMark(env, await env.STATE.get("trip_current", "json"));
  let note = "";
  if (event === "start") {
    if (trip && trip.endAt && at - trip.endAt < CARPLAY_GRACE_MS) {
      delete trip.endAt; // CarPlay dropped for a moment: same trip
      await kvPut(env, "trip_end_mark", JSON.stringify({ start: trip.start.t, at: 0 }));
      await kvPut(env, "trip_current", JSON.stringify(trip));
      return new Response(JSON.stringify({ ok: true, note: "trip resumed after a short CarPlay drop" }), { headers: { "content-type": "application/json" } });
    }
    if (trip && trip.endAt) { await finishTrip(env, trip, trip.lastDriving); trip = null; }
    if (!trip) {
      // The trip was already closed by the measurement right after the blip: reopen it.
      const closed = await env.STATE.get("trip_last_closed", "json");
      const ended = closed?.trip?.endAt;
      if (closed && typeof ended === "number" && at - ended < CARPLAY_GRACE_MS && Date.now() - closed.closedAt < 30 * 60e3) {
        trip = closed.trip;
        delete trip.endAt;
        await kvPut(env, "trip_end_mark", JSON.stringify({ start: trip.start.t, at: 0 }));
        const trips = (await env.STATE.get("trips", "json")) || [];
        const kept = trips.filter((x) => x.start !== trip.start.t);
        if (kept.length !== trips.length) await kvPut(env, "trips", JSON.stringify(kept));
        await kvPut(env, "trip_current", JSON.stringify(trip));
        try { await env.STATE.delete("trip_last_closed"); } catch { /* best effort */ }
        return new Response(JSON.stringify({ ok: true, note: "trip reopened after a short CarPlay drop" }), { headers: { "content-type": "application/json" } });
      }
    }
    if (!trip) {
      const snap = newerSnap(await env.STATE.get("snapshot", "json"), memSnap);
      if (snap && typeof snap.odometerKm === "number" && snap.charging !== true) {
        const lastEnd = await env.STATE.get("trip_last_end", "json");
        const start = { t: at, soc: snap.soc, odo: snap.odometerKm }; // parked values, CarPlay's time
        trip = { start, last: start, lastMoveT: at, lastOdoT: at, lastDriving: start, binKm: Array(10).fill(0), unbinnedKm: 0,
          driveMs: 0, tempSum: 0, tempN: 0, parkedH: lastEnd ? r1((at - lastEnd.t) / 3600000) : null, startedBy: "carplay" };
        await kvPut(env, "trip_current", JSON.stringify(trip));
        note = "trip started";
      } else note = "no usable snapshot (charging or no odometer)";
    } else note = "trip already running";
  } else if (trip) {
    trip.endAt = at;
    await kvPut(env, "trip_end_mark", JSON.stringify({ start: trip.start.t, at }));
    await kvPut(env, "trip_current", JSON.stringify(trip));
    note = "trip ends with the next measurement (or in 15 min)";
  } else note = "no open trip";
  return new Response(JSON.stringify({ ok: true, note }), { headers: { "content-type": "application/json" } });
}

// kWh Maps was given per trip. Older trips have no stored factor: use the calibration the trips
// before them gave (what the Worker would have sent at that time; 1 before there was one).
function withMapsKwh(trips) {
  return trips.map((t, i) => {
    const f = typeof t.mapsFactor === "number" ? t.mapsFactor : (tripCalibration(trips.slice(0, i), t.tempC)?.factor ?? 1);
    return { ...t, mapsFactor: f, mapsKwh: t.predictedKwh * f };
  });
}

// One row per 5 C band from the coldest to the warmest known (and today's): consumption factor
// and how much of the charge curve is learned with a warm / cold battery.
async function bandRows(env, bands, tempC) {
  const sum = bandSummary(bands);
  const charge = {};
  const list = await env.STATE.list({ prefix: "learn_charge_" });
  for (const k of list.keys) {
    const m = k.name.match(/^learn_charge_(-?\d+)(_w)?$/);
    if (!m) continue;
    const d = await env.STATE.get(k.name, "json");
    const pts = (d?.bins || []).filter((b) => b.length).length;
    (charge[m[1]] ||= {})[m[2] ? "warm" : "cold"] = pts;
  }
  const keys = [...Object.keys(sum), ...Object.keys(charge)].map(Number);
  const now = typeof tempC === "number" ? Number(tempBand(tempC)) : null;
  if (now != null) keys.push(now);
  if (!keys.length) return [];
  const rows = [];
  for (let b = Math.max(...keys); b >= Math.min(...keys); b -= 5) {
    const s = sum[String(b)];
    rows.push({
      band: b, km: s?.km ?? 0, n: s?.n ?? 0, factor: s && s.km >= BAND_MIN_KM ? s.factor : null,
      chargeWarm: charge[String(b)]?.warm ?? 0, chargeCold: charge[String(b)]?.cold ?? 0, current: b === now,
    });
  }
  return rows;
}

async function tripsEndpoint(request, env) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });
  const trips = (await env.STATE.get("trips", "json")) || [];
  const t = (await outdoorTempInfo(env, null)).t;
  const bands = await getBands(env, trips);
  return new Response(JSON.stringify({
    // Shown as driven: parts split by a short stop are one trip; `counted` = used for calibration.
    // Energy as the battery percentage shows it (SoC x capacity), the same as Maps and the
    // calibration use; the dongle's own reading stays available as kwhObd.
    trips: joinShortStops(withMapsKwh(trips)).slice(-50).reverse().map((x) => ({
      ...x, kwh: r1(socKwh(x)), kwhPer100: r1((socKwh(x) / x.km) * 100),
      ratio: Math.round(calRatio(x) * 100) / 100, kwhObd: x.kwhSource === "obd" ? x.kwh : undefined,
      counted: tripCounts(x),
      mapsPer100: r1((x.mapsKwh / x.km) * 100), mapsRatio: Math.round((socKwh(x) / x.mapsKwh) * 100) / 100,
    })),
    current: await env.STATE.get("trip_current", "json"),
    calibration: bandCalibration(bands, trips, t), temperatureC: t,
    bands: await bandRows(env, bands, t),
  }), { headers: { "content-type": "application/json" } });
}

// ---------- Consumption shape over Maps' 10 consumption values ----------
// Hypothesis (being tested): the 10 values are speed bins, slow -> fast. Assumed mapping:
// 0-3 city, 4-6 country road, 7-9 motorway. The app multiplies the baseline vector by the
// shape element-wise and then rescales its mean to the consumption figure, so a shape only
// redistributes consumption between speeds; the overall mean is unchanged.
const SHAPE_TESTS = {
  "test-fast": [0.7, 0.7, 0.7, 0.7, 1, 1, 1, 1.45, 1.45, 1.45],
  "test-slow": [1.45, 1.45, 1.45, 1.45, 1, 1, 1, 0.7, 0.7, 0.7],
  "test-mid": [1, 1, 1, 1, 1, 1.6, 1.6, 1, 1, 1], // only ~100-140 km/h if bins are ~20 km/h wide
};
// Confirmed by route tests on 2026-11-19 (only bins 5-6 dearer => Maps added a charging stop on a
// 175 km motorway route; city route unchanged): the bins are ~20 km/h wide, 0-20 ... 180-200 km/h.
const SHAPE_BINS = { city: [0, 1, 2], road: [3, 4], motorway: [5, 6, 7, 8, 9] };
const BIN_KMH = [10, 30, 50, 70, 90, 110, 130, 150, 170, 190];
// Typical share of distance per bin (Danish mixed driving), used only to anchor the curve so the
// distance-weighted average equals the measured/estimated consumption.
const BIN_MIX = [0.03, 0.12, 0.15, 0.12, 0.18, 0.2, 0.15, 0.05, 0, 0];

// Traction energy of an ID.3 (CdA ~0.63 m2, ~1.9 t, rolling 0.010, drivetrain 85 %), kWh/100 km.
function physicsKwhPer100(kmh) {
  const v = kmh / 3.6;
  const newtons = 0.5 * 1.25 * 0.63 * v * v + 0.010 * 1900 * 9.81;
  return newtons / 3.6 / 0.85 / 10;
}

// Speed bins (traction only, kWh/100 km) + auxiliary power (W) for Maps, anchored to `overall`.
// Winter overhead is split physically: cold air/tyres raise traction a little (kt), cabin and
// battery heating are a POWER (W) that Maps applies per hour -- so a 10 km/h queue costs more per
// km than the motorway, as in reality. Whatever remains is spread proportionally (s) so that the
// distance-weighted mix equals the measured/estimated consumption.
function physicsBins(overall, tempC) {
  if (!(overall > 5)) return null;
  const T = typeof tempC === "number" ? tempC : 8;
  const kt = Math.min(1.3, Math.max(1, 1 + 0.012 * (15 - T)));
  const auxKw = learnedAuxKw(T) ?? Math.min(3, Math.max(0.4, 0.4 + 0.08 * (15 - T)));
  const sumMix = BIN_MIX.reduce((a, b) => a + b, 0);
  const trac = BIN_KMH.map(physicsKwhPer100);
  const w = BIN_MIX.reduce((a, m, i) => a + m * trac[i], 0) / sumMix;
  const perKw = BIN_MIX.reduce((a, m, i) => a + m * (100 / BIN_KMH[i]), 0) / sumMix; // kWh/100 km per kW
  const s = Math.min(1.6, Math.max(0.7, overall / (kt * w + auxKw * perKw)));
  return {
    bins: trac.map((x) => Math.round(Math.min(60, Math.max(4, x * kt * s)) * 10) / 10),
    auxW: Math.round(auxKw * s * 1000),
  };
}

function consumptionShape(mode, bySpeed) {
  if (SHAPE_TESTS[mode]) return SHAPE_TESTS[mode];
  if (mode !== "learned" || !bySpeed) return null;
  const vals = Object.values(bySpeed).map((c) => c.kwhPer100).filter((v) => v > 0);
  if (vals.length < 2) return null; // need at least two speed classes to say anything
  const mean = vals.reduce((a, b) => a + b, 0) / vals.length;
  const shape = Array(10).fill(1);
  for (const [cls, idx] of Object.entries(SHAPE_BINS)) {
    const v = bySpeed[cls]?.kwhPer100;
    if (v > 0) for (const i of idx) shape[i] = Math.round(Math.min(1.8, Math.max(0.55, v / mean)) * 100) / 100;
  }
  return shape;
}

async function shapeEndpoint(request, env) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });
  const set = url.searchParams.get("set");
  if (set !== null) {
    if (!["off", "physics", "learned", ...Object.keys(SHAPE_TESTS)].includes(set)) return new Response("set must be off|physics|learned|test-fast|test-slow|test-mid", { status: 400 });
    await kvPut(env, "consumption_shape_mode", set);
  }
  const mode = (await env.STATE.get("consumption_shape_mode")) || "physics";
  return new Response(JSON.stringify({ mode, tests: SHAPE_TESTS, bins: SHAPE_BINS }), { headers: { "content-type": "application/json" } });
}

async function trimEndpoint(request, env) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });
  for (const [param, key] of [["set", "consumption_trim"], ["setLearned", "consumption_trim_learned"]]) {
    const raw = url.searchParams.get(param);
    if (raw === null) continue;
    const v = Number(raw);
    if (!(v >= 0.7 && v <= 1.6)) return new Response("trim must be 0.7-1.6", { status: 400 });
    await kvPut(env, key, String(v));
  }
  return new Response(JSON.stringify({
    carEstimateTrim: Number(await env.STATE.get("consumption_trim")) || DEFAULT_CONSUMPTION_TRIM,
    learnedTrim: Number(await env.STATE.get("consumption_trim_learned")) || 1.0,
    note: "set= adjusts the car-estimate margin, setLearned= the margin on measured consumption (Maps calibration)",
  }), { headers: { "content-type": "application/json" } });
}

async function learnEndpoint(request, env) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });
  const out = {
    anchor: await env.STATE.get("learn_anchor", "json"),
    pending: await env.STATE.get("learn_pending", "json"),
    consumption: await env.STATE.get("learn_cons", "json"),
    consumptionBySpeedRaw: await env.STATE.get("learn_cons_speed", "json"),
    chargeSession: await env.STATE.get("charge_session", "json"),
    learnError: (await env.STATE.get("learn_error")) || null,
    recentMeasurements: ((await env.STATE.get("measure_log", "json")) || []).slice(-15),
    connectorsSeen: await env.STATE.get("connectors_seen", "json"),
    capacityChecks: await env.STATE.get("capacity_checks", "json"),
    chargeBands: {},
  };
  const list = await env.STATE.list({ prefix: "learn_charge_" });
  for (const k of list.keys) {
    const d = await env.STATE.get(k.name, "json");
    out.chargeBands[k.name.replace("learn_charge_", "")] = {
      sessions: d.sessions, samplesPerDecile: d.bins.map((b) => b.length), p80kW: d.bins.map((b) => (b.length ? percentile(b, 0.8) : null)),
    };
  }
  return new Response(JSON.stringify(out, null, 1), { headers: { "content-type": "application/json" } });
}

// ---------- Dynamic model hints (capacity, consumption, charging) ----------
//
// The iOS app ships a baseline profile (id3.json). These hints let it adapt:
//  * capacityKwhNet       from Smartcar NominalCapacity (gross) x 0.94
//  * consumptionKwhPer100 implied by the car's OWN range estimate:
//                         net kWh / (range / SoC) -- it tracks cold weather,
//                         driving style and HVAC without us modelling them.
//  * chargePowerScale     relative to the baseline curve, which is calibrated
//                         to ~6 C. Heuristic until real sessions are logged.

const REF_TEMP_C = 6;
// Interim margin: the car's own estimate is a mixed-driving average, motorway use at ~6 C is
// clearly higher. Replaced by data from real trips and Maps' predictions (see /trim).
const DEFAULT_CONSUMPTION_TRIM = 1.15;
const WEATHER_TTL_MS = 30 * 60 * 1000;

async function refreshWeather(env) {
  try {
    // Generic central-Denmark coordinates (no personal location is sent).
    const r = await fetch("https://api.open-meteo.com/v1/forecast?latitude=55.7&longitude=11.5&current=temperature_2m",
      { signal: AbortSignal.timeout(3000) });
    if (!r.ok) return null;
    const t = (await r.json())?.current?.temperature_2m;
    if (typeof t !== "number") return null;
    await kvPut(env, "weather", JSON.stringify({ t, at: Date.now() }));
    return t;
  } catch { return null; }
}

// KV writes can fail (e.g. the free plan's 1000 writes/day). A failed write must never take
// /status or the webhook down, so writes are best effort and the newest measurement is also
// kept in this isolate's memory, which /status prefers when it is newer than KV's copy.
let kvWriteError = null;
async function kvPut(env, key, value, opts) {
  try { await env.STATE.put(key, value, opts); kvWriteError = null; }
  catch (e) { kvWriteError = `${new Date().toISOString()} ${e.message || e}`; }
}
let memSnap = null;
let memLastPoll = 0;
const newerSnap = (a, b) => (!a ? b : !b ? a : ((b.measuredAt || 0) > (a.measuredAt || 0) ? b : a));

// Rarely-changing keys: let Cloudflare's edge cache answer (cacheTtl >= 30 s) instead of a cold
// KV round trip. /status must be fast: Maps waits for it, and a slow answer means a timeout.
const kvJsonCached = (env, key, ttl = 60) => env.STATE.get(key, { type: "json", cacheTtl: ttl });
const kvTextCached = (env, key, ttl = 60) => env.STATE.get(key, { type: "text", cacheTtl: ttl });

async function outdoorTempInfo(env, ctx) {
  const car = await kvJsonCached(env, "car_temp");
  if (car && Date.now() - car.at < 3 * 3600 * 1000) return { t: car.t, source: "car" };
  const t = await outdoorTemp(env, ctx);
  return { t, source: "weather" };
}

async function outdoorTemp(env, ctx) {
  const c = await kvJsonCached(env, "weather");
  if (c && Date.now() - c.at < WEATHER_TTL_MS) return c.t;
  if (c) { // stale: answer now, refresh for next time
    if (ctx && ctx.waitUntil) ctx.waitUntil(refreshWeather(env));
    return c.t;
  }
  return refreshWeather(env); // nothing cached yet
}

async function buildModel(env, snap, ctx) {
  // Independent reads run in parallel: sequential cold KV reads were what made /status slow.
  const [grossRaw, ti, estPrev, trimCarRaw, trimLearnedRaw, recentDrive, shapeMode, trips, openTrip] = await Promise.all([
    kvTextCached(env, "sc_capacity", 300),
    outdoorTempInfo(env, ctx),
    kvJsonCached(env, "cons_estimate"),
    kvTextCached(env, "consumption_trim"),
    kvTextCached(env, "consumption_trim_learned"),
    env.STATE.get("recent_drive", "json"),
    env.STATE.get("consumption_shape_mode"),
    kvJsonCached(env, "trips"),
    env.STATE.get("trip_current", "json"),
  ]);
  const warm = !!(recentDrive && Date.now() - recentDrive.at < 45 * 60 * 1000);
  learnAux(trips || []);
  const net = Math.round((Number(grossRaw) || 82) * 0.94);
  const model = { capacityKwhNet: net, referenceTempC: REF_TEMP_C };
  const t = ti.t;
  if (typeof t === "number") {
    model.temperatureC = Math.round(t * 10) / 10;
    model.temperatureSource = ti.source; // "car" (the car's own thermometer) or "weather"
    const scale = Math.min(2.0, Math.max(0.55, 1 + 0.08 * (t - REF_TEMP_C)));
    model.chargePowerScale = Math.round(scale * 20) / 20; // steps of 0.05: keeps Maps from re-routing on noise
  }
  if (snap && snap.soc >= 0.15 && snap.rangeKm > 0) {
    const kmAt100 = snap.rangeKm / snap.soc;
    model.consumptionKwhPer100 = Math.round((net * 100 / kmAt100) * 10) / 10;
    model.consumptionSource = "car-estimate";
    // Remember it: below 15 % range/SoC is too noisy to trust, but Maps still needs a realistic
    // number exactly then. Written rarely (>= 3 % change or older than 6 h) to spare KV writes.
    try {
      const prev = estPrev;
      if (!prev || Math.abs(prev.v - model.consumptionKwhPer100) / prev.v >= 0.03 || Date.now() - prev.at > 6 * 3600 * 1000) {
        await kvPut(env, "cons_estimate", JSON.stringify({ v: model.consumptionKwhPer100, at: Date.now() }));
      }
    } catch { /* best effort */ }
  } else if (snap) {
    const prev = estPrev;
    if (prev && typeof prev.v === "number") { model.consumptionKwhPer100 = prev.v; model.consumptionSource = "car-estimate"; }
  }
  // Real driving beats the car's estimate once we have >= 40 km in this temperature band.
  const [lc, bySpeed, cc] = await Promise.all([
    learnedConsumption(env, t), learnedSpeedConsumption(env, t), learnedChargeCurve(env, t, warm),
  ]);
  if (lc) { model.consumptionKwhPer100 = lc.value; model.consumptionSource = "learned"; model.learnedKm = lc.km; }
  // Calibration against Maps' own predictions (see /trim). Maps follows the numbers it is
  // given, so if its arrival SoC is consistently too optimistic this factor lifts them.
  const isLearned = model.consumptionSource === "learned";
  const trim = Number(isLearned ? trimLearnedRaw : trimCarRaw) || (isLearned ? 1.0 : DEFAULT_CONSUMPTION_TRIM);
  if (model.consumptionKwhPer100) {
    model.consumptionTrim = trim;
    model.consumptionKwhPer100 = Math.round(model.consumptionKwhPer100 * trim * 10) / 10;
  }
  if (Object.keys(bySpeed).length) model.consumptionBySpeed = bySpeed;
  const mode = shapeMode || "physics"; // default since the bin meaning was confirmed
  const cal = mode === "physics" ? bandCalibration((await kvJsonCached(env, "temp_bands")) || bandsFromTrips(trips || []), trips || [], t) : null;
  if (cal) {
    // Calibrated by your own trips: physics x (actual/predicted). Replaces car estimate + margin.
    const p = physicsParts(t);
    const f = cal.factor * (Number(trimLearnedRaw) || 1.0);
    model.consumptionBinsKwhPer100 = p.trac.map((x) => Math.round(Math.min(60, Math.max(4, x * p.kt * f)) * 10) / 10);
    // Measured heating is not scaled by the trip factor: the factor then calibrates driving only.
    model.auxPowerW = Math.round(p.auxKw * (p.auxLearned ? 1 : f) * 1000);
    if (p.auxLearned) model.auxPowerSource = "measured";
    const sumMix = BIN_MIX.reduce((a, b) => a + b, 0);
    model.consumptionKwhPer100 = r1(BIN_MIX.reduce((a, m, i) => a + m * (model.consumptionBinsKwhPer100[i] + (model.auxPowerW / 1000 / BIN_KMH[i]) * 100), 0) / sumMix);
    model.consumptionSource = "trips";
    model.consumptionTrim = Number(trimLearnedRaw) || 1.0;
    model.tripCalibration = cal;
    model.consumptionShapeMode = "trips";
  } else if (mode === "physics" && model.consumptionKwhPer100) {
    const ph = physicsBins(model.consumptionKwhPer100, t);
    if (ph) { model.consumptionBinsKwhPer100 = ph.bins; model.auxPowerW = ph.auxW; model.consumptionShapeMode = "physics"; }
  } else {
    const shape = consumptionShape(mode, bySpeed);
    if (shape) { model.consumptionShape = shape; model.consumptionShapeMode = mode; }
  }
  if (cc) {
    model.chargeCurveKw = cc.curveKw; model.chargeSessions = cc.sessions; model.chargeCurveWarm = !!cc.warm;
    if (cc.borrowedBand != null) model.chargeCurveBand = cc.borrowedBand;
    const ab = cc.borrowedBand ?? Number(tempBand(t));
    if (isFinite(ab)) model.chargeCurveActive = { band: ab, warm: !!cc.warm };
  }
  try { model.chargeCurves = await allChargeCurves(env); } catch (_) { /* chart only */ }
  model.batteryWarm = warm;
  // Cold start: extra heating power while the car warms up (first 15 min after >= 1 h parked).
  // Maps applies aux power to the WHOLE route, so the full boost made it start several pp too low
  // and then jump when the boost ended (30 Nov: aux 3500 -> 1955 W, mean 25.1 -> 22.6 after
  // 15 min). Instead the warm-up energy still to come is spread over an assumed hour of driving:
  // a quarter of the boost when planning, fading linearly to zero by the end of the warm-up.
  if (model.auxPowerW) {
    const now = Date.now();
    const parkedH = recentDrive ? (now - recentDrive.at) / 3600000 : null;
    const remainingH = openTrip
      ? (isColdStart(openTrip.parkedH) ? Math.max(0, WARMUP_H - (now - openTrip.start.t) / 3600000) : 0)
      : (isColdStart(parkedH) ? WARMUP_H : 0);
    if (remainingH > 0) {
      const boostW = Math.round((coldBoostKw(t) * remainingH / COLD_SPREAD_H) * 1000 / 50) * 50;
      model.auxPowerW += boostW;
      model.coldStartBoostW = boostW;
      // Reflect it in the mean so the extension sees a model change and re-pushes when it ends.
      const sumMix = BIN_MIX.reduce((a, b) => a + b, 0);
      const perKw = BIN_MIX.reduce((a, m, i) => a + m * (100 / BIN_KMH[i]), 0) / sumMix;
      model.consumptionKwhPer100 = r1(model.consumptionKwhPer100 + (boostW / 1000) * perKw);
    }
  }
  return model;
}

// While driving, VW reports the SoC only every 2-8 min. Between reports, project it forward with
// this drive's own drop rate, so Maps is not left on a value that is minutes old (it then shows
// "connection lost"). Conservative: only during an open trip, 2-15 min after the last report,
// and never more than 3 pp below it.
async function estimateSocNow(env, snap) {
  if (snap.charging === true || typeof snap.soc !== "number" || typeof snap.measuredAt !== "number") return null;
  const age = Date.now() - snap.measuredAt;
  // Only Maps uses this (the app and widget show VW's value). 23 Nov: VW was 6 min / 2 pp behind
  // the dashboard on arrival, so Maps said 53 % where the car would arrive with ~51 %.
  if (age < 2 * 60e3 || age > 15 * 60e3) return null;
  const trip = await withEndMark(env, await kvJsonCached(env, "trip_current", 30), true);
  if (!trip || trip.endAt) return null;
  const log = (await kvJsonCached(env, "measure_log", 30)) || [];
  const recent = log.filter((e) => e.ch !== true && typeof e.soc === "number" && e.t <= snap.measuredAt && snap.measuredAt - e.t <= 20 * 60e3);
  const first = recent[0];
  if (!first || snap.measuredAt - first.t < 5 * 60e3) return null;
  const rate = (first.soc - snap.soc) / (snap.measuredAt - first.t); // per ms
  if (!(rate > 0)) return null;
  return Math.round((snap.soc - Math.min(0.03, rate * age)) * 1000) / 1000;
}

async function statusEndpoint(request, env, ctx) {
  const url = new URL(request.url);
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token");
  if (!env.STATUS_TOKEN || token !== env.STATUS_TOKEN) return new Response("unauthorized", { status: 401 });

  let [snap, lastPollRaw, lastErrorRaw] = await Promise.all([
    env.STATE.get("snapshot", "json"), env.STATE.get("last_poll_at"), env.STATE.get("last_poll_error"),
  ]);
  snap = newerSnap(snap, memSnap);
  const lastPoll = Math.max(Number(lastPollRaw || 0), memLastPoll);
  const force = url.searchParams.get("refresh") === "1";
  // Fresh or charging: poll often. Parked with old data: every 15 min is plenty (saves KV writes).
  const active = snap && (snap.charging === true || Date.now() - (snap.measuredAt || 0) < 15 * 60 * 1000);
  const due = force || Date.now() - lastPoll > (active ? POLL_MIN_INTERVAL_MS : 15 * 60 * 1000);

  if (due) {
    if (!snap || force) {
      await pollSafely(env); // nothing to show yet: wait for it
      snap = newerSnap(await env.STATE.get("snapshot", "json"), memSnap);
    } else if (ctx && ctx.waitUntil) {
      ctx.waitUntil(pollSafely(env)); // answer fast, refresh for the next call
    }
  }

  const lastError = lastErrorRaw || null;
  if (!snap) {
    return new Response(JSON.stringify({ available: false, lastError }), { headers: { "content-type": "application/json" } });
  }
  const ageSec = Math.round((Date.now() - (snap.measuredAt || snap.receivedAt)) / 1000);
  const model = await buildModel(env, snap, ctx);
  // While charging: this session's samples (SoC, kW) for the app's live charging chart.
  let chargeSession = null;
  if (snap.charging === true) {
    const sess = await env.STATE.get("charge_session", "json");
    if (sess) {
      chargeSession = { startedAt: sess.startedAt, warm: !!sess.warm,
        samples: (sess.samples || []).filter((x) => typeof x.kw === "number").slice(-120).map((x) => ({ t: x.t, soc: x.soc, kw: x.kw })) };
      // Webhook snapshots carry no power: show the latest session sample instead of nothing.
      // Prefer a real reading from the last 15 min over a value derived from the SoC slope.
      const all = sess.samples || [];
      const real = [...all].reverse().find((x) => typeof x.kw === "number" && !x.derived && snap.measuredAt - x.t <= 15 * 60e3);
      const last = real || chargeSession.samples[chargeSession.samples.length - 1];
      if (typeof snap.wattageW !== "number" && last) snap = { ...snap, wattageW: Math.round(last.kw * 1000) };
    }
  }
  if (snap.charging === true && typeof snap.minutesToFull === "number" && typeof snap.minutesToFullAt === "number") {
    snap = { ...snap, minutesToFull: Math.max(1, Math.round(snap.minutesToFull - (Date.now() - snap.minutesToFullAt) / 60000)) };
  }
  const socEstimate = await estimateSocNow(env, snap);
  // Driving = a trip is open. The apps use it to judge how fast VW's value goes stale.
  const tripNow = await withEndMark(env, await kvJsonCached(env, "trip_current", 30), true);
  const driving = !!(tripNow && !tripNow.endAt) && snap.charging !== true;
  return new Response(JSON.stringify({ available: true, ageSeconds: ageSec, lastError, kvWriteError, model, chargeSession, socEstimate, driving, ...snap }),
    { headers: { "content-type": "application/json" } });
}
