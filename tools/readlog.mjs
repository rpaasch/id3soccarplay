// Fetches the app's encrypted log from the Worker and decrypts it (see Sources/App/LogUploader.swift).
// Usage: node tools/readlog.mjs <file with the status token> [> log.txt]
import fs from "fs";
import zlib from "zlib";

const token = fs.readFileSync(process.argv[2], "utf8").trim();
const res = await fetch("https://id3.78fvr47qyz.workers.dev/log", { headers: { authorization: `Bearer ${token}` } });
if (!res.ok) { console.error(`HTTP ${res.status}`); process.exit(1); }
const buf = Buffer.from(await res.arrayBuffer());
if (buf.subarray(0, 5).toString() !== "ID3L1") { console.error("not an encrypted log"); process.exit(1); }
const ikm = await crypto.subtle.importKey("raw", new TextEncoder().encode(token), "HKDF", false, ["deriveKey"]);
const key = await crypto.subtle.deriveKey(
  { name: "HKDF", hash: "SHA-256", salt: new TextEncoder().encode("id3maps-log-v1"), info: new TextEncoder().encode("log") },
  ikm, { name: "AES-GCM", length: 256 }, false, ["decrypt"]);
const iv = buf.subarray(5, 17), ct = buf.subarray(17);
const plain = Buffer.from(await crypto.subtle.decrypt({ name: "AES-GCM", iv }, key, ct));
process.stdout.write(zlib.inflateRawSync(plain).toString("utf8"));
