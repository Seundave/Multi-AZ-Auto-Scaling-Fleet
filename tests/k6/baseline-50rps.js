// Constant 50 requests per second against /health.
// DURATION (default 10m) and TARGET_URL are passed with -e. Run through Docker with:
//   docker run --rm -i -e DURATION=20s -e TARGET_URL="$ALB_URL" grafana/k6 run - < tests/k6/baseline-50rps.js
import http from 'k6/http';
import { check } from 'k6';

const DURATION = __ENV.DURATION || '10m';
const TARGET_URL = __ENV.TARGET_URL || 'http://localhost:8080';

export const options = {
  scenarios: {
    steady: {
      executor: 'constant-arrival-rate',
      rate: 50,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: 20,
      maxVUs: 100,
    },
  },
  thresholds: {
    http_req_duration: ['p(95)<300'],
    http_req_failed: ['rate<0.001'],
  },
};

export default function () {
  const res = http.get(`${TARGET_URL}/health`);
  check(res, {
    'status is 200': (r) => r.status === 200,
    'reports Healthy': (r) => r.body && r.body.indexOf('Healthy') !== -1,
  });
}
