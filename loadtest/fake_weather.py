"""Stand-in for WeatherAPI's forecast.json, so a load test costs no API quota."""

import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PAYLOAD = json.dumps(
    {
        "location": {
            "name": "Testville", "region": "Test", "country": "India", "lat": 28.6, "lon": 77.2,
            "tz_id": "Asia/Kolkata", "localtime": "2026-12-16 12:00", "localtime_epoch": 1797402600,
        },
        "current": {
            "condition": {"text": "Partly cloudy", "code": 1003, "icon": "//example.invalid/i.png"},
            "is_day": 1, "temp_c": 22.0, "feelslike_c": 22.0, "humidity": 60, "wind_kph": 10.0,
            "pressure_mb": 1012.0, "cloud": 40,
        },
        "forecast": {
            "forecastday": [
                {
                    "date": "2026-12-16",
                    "astro": {"sunrise": "07:05 AM", "sunset": "05:30 PM"},
                    "day": {"daily_chance_of_rain": 20},
                    "hour": [],
                }
            ]
        },
    }
).encode()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(PAYLOAD)))
        self.end_headers()
        self.wfile.write(PAYLOAD)

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("0.0.0.0", 8081), Handler).serve_forever()
