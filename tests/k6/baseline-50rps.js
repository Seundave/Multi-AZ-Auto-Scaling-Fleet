import http from 'k6/http';
import { check } from 'k6';

export const options = {
  scenarios: {
    baseline_50_rps: {
      executor: 'constant-arrival-rate',
      rate: 50,
      timeUnit: '1s',
      duration: '10m',
      preAllocatedVUs: 30,
      maxVUs: 150,
    },
  },
  thresholds: {
    http_req_duration: ['p(95)<=300'],
    'http_req_failed': ['rate<0.001'],
  },
};

export default function () {
  const targetUrl = __ENV.TARGET_URL;

  if (!targetUrl) {
    throw new Error('TARGET_URL is required');
  }

  const res = http.get(targetUrl, { timeout: '5s' });

  check(res, {
    'status is 200': (r) => r.status === 200,
    'not 5xx': (r) => r.status < 500,
  });
}
