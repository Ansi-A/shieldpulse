import http from 'k6/http';
import { check, sleep } from 'k6';
import { Trend, Rate } from 'k6/metrics';

const BASE_URL = (__ENV.BASE_URL || 'http://127.0.0.1:8000').replace(/\/$/, '');

const gpsPublishMs = new Trend('gps_publish_duration_ms', true);
const gpsFetchMs = new Trend('gps_fetch_duration_ms', true);
const healthMs = new Trend('health_duration_ms', true);
const errorRate = new Rate('shieldpulse_errors');

export const options = {
  stages: [
    { duration: '10s', target: 20 }, // Warm-up: 20 concurrent active users
    { duration: '20s', target: 75 }, // Stress: 75 concurrent users hammering GPS + reads
    { duration: '15s', target: 0 },  // Cooldown
  ],
  thresholds: {
    http_req_failed: ['rate<0.02'],
    shieldpulse_errors: ['rate<0.02'],
    gps_publish_duration_ms: ['p(95)<300'],
    gps_fetch_duration_ms: ['p(95)<250'],
  },
};

// Valid base64 fixtures matching ShieldPulse AES-256-GCM & X25519 schemas
const SAMPLE_PUBKEY = 'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=';
const SAMPLE_KEY_ENVELOPE = JSON.stringify({
  algorithm: 'X25519-HKDF-SHA256-AES256-GCM',
  ephemeral_public_key: SAMPLE_PUBKEY,
  nonce: 'MTIzNDU2Nzg5MDEy',
  ciphertext: 'azYtc3RyZXNzLWtleS1lbnZlbG9wZQ==',
  mac: 'MDEyMzQ1Njc4OWFiY2RlZg==',
});

const SAMPLE_GPS_PACKET = JSON.stringify({
  key_version: 1,
  algorithm: 'AES-256-GCM',
  nonce: 'YWJjZGVmZ2hpamts',
  ciphertext: 'ZW5jcnlwdGVkLWNvb3Jkcy1rNi1sb2FkdGVzdA==',
  mac: 'ZmVkY2JhOTg3NjU0MzIxMA==',
});

export function setup() {
  const health = http.get(`${BASE_URL}/health`);
  check(health, { 'setup /health is 200': (r) => r.status === 200 });

  const ts = Date.now();
  const email = `k6_loadtest_${ts}@example.com`;
  const regRes = http.post(
    `${BASE_URL}/api/v1/auth/register`,
    JSON.stringify({
      email,
      password: 'StrongPassword!2026',
      full_name: 'k6 LoadTester',
    }),
    { headers: { 'Content-Type': 'application/json' } }
  );

  if (regRes.status !== 201) {
    throw new Error(`k6 setup register failed (${regRes.status}): ${regRes.body}`);
  }

  const token = regRes.json('access_token');
  const authHeaders = {
    Authorization: `Bearer ${token}`,
    'Content-Type': 'application/json',
  };

  http.put(
    `${BASE_URL}/api/v1/users/me/public-key`,
    JSON.stringify({ public_key_b64: SAMPLE_PUBKEY }),
    { headers: authHeaders }
  );

  const circleRes = http.post(
    `${BASE_URL}/api/v1/circles`,
    JSON.stringify({
      name: `k6 Stress Circle ${ts}`,
      encrypted_key_envelope: SAMPLE_KEY_ENVELOPE,
    }),
    { headers: authHeaders }
  );

  if (circleRes.status !== 201) {
    throw new Error(`k6 setup circle failed (${circleRes.status}): ${circleRes.body}`);
  }

  return {
    token,
    circleId: circleRes.json('id'),
  };
}

export default function (data) {
  const headers = {
    Authorization: `Bearer ${data.token}`,
    'Content-Type': 'application/json',
  };

  // 1. Health check
  const h = http.get(`${BASE_URL}/health`);
  healthMs.add(h.timings.duration);
  const hOk = check(h, { 'health 200': (r) => r.status === 200 });

  // 2. Publish AES-256-GCM encrypted GPS location (heaviest write path)
  const pub = http.put(
    `${BASE_URL}/api/v1/circles/${data.circleId}/location`,
    SAMPLE_GPS_PACKET,
    { headers }
  );
  gpsPublishMs.add(pub.timings.duration);
  const pubOk = check(pub, { 'gps publish 200': (r) => r.status === 200 });

  // 3. Fetch circle encrypted locations (read path)
  const getLocs = http.get(
    `${BASE_URL}/api/v1/circles/${data.circleId}/locations`,
    { headers }
  );
  gpsFetchMs.add(getLocs.timings.duration);
  const getOk = check(getLocs, { 'gps fetch 200': (r) => r.status === 200 });

  errorRate.add(!(hOk && pubOk && getOk));

  // Realistic mobile cadence (~1 cycle/sec per active VU = hundreds of mobile users)
  sleep(0.5);
}

export function teardown(data) {
  // Clean up the synthetic stress circle so user DB stays tidy
  if (data && data.token && data.circleId) {
    http.del(`${BASE_URL}/api/v1/circles/${data.circleId}`, null, {
      headers: { Authorization: `Bearer ${data.token}` },
    });
  }
}
