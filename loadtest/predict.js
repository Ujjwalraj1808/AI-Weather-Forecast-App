// Ramps virtual users against /predict-rain, which runs the ML model on every request.
// The forecast itself comes from the app's 10-minute cache, filled from the fake API.
import http from "k6/http";
import { check } from "k6";

const target = __ENV.TARGET || "http://web:8000";

export const options = {
  stages: [
    { duration: "30s", target: 10 },
    { duration: "3m", target: 30 },
    { duration: "30s", target: 0 },
  ],
  thresholds: {
    http_req_failed: ["rate<0.01"],
    http_req_duration: ["p(95)<1000"],
  },
};

export default function () {
  const res = http.get(`${target}/predict-rain?city=id:1`);
  check(res, { "status is 200": (r) => r.status === 200 });
}
