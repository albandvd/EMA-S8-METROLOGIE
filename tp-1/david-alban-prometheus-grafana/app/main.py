import random
import time

from flask import Flask, jsonify, Response
from prometheus_client import Counter, Histogram, Gauge, generate_latest, CONTENT_TYPE_LATEST

app = Flask(__name__)

REQUESTS_TOTAL = Counter(
    'http_requests_total',
    'Total HTTP requests',
    ['method', 'endpoint', 'status']
)

REQUEST_DURATION = Histogram(
    'http_request_duration_seconds',
    'HTTP request duration in seconds',
    ['method', 'endpoint'],
    buckets=[0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5]
)

QUEUE_SIZE = Gauge(
    'app_queue_size',
    'Simulated internal processing queue size (0-100)'
)


@app.route('/metrics')
def metrics():
    return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)


@app.route('/health')
def health():
    REQUESTS_TOTAL.labels(method='GET', endpoint='/health', status='200').inc()
    return jsonify({'status': 'ok'})


@app.route('/')
def index():
    start = time.time()
    REQUESTS_TOTAL.labels(method='GET', endpoint='/', status='200').inc()
    REQUEST_DURATION.labels(method='GET', endpoint='/').observe(time.time() - start)
    return jsonify({'message': 'OK', 'version': '1.0.0'})


@app.route('/process')
def process():
    start = time.time()
    size = random.randint(0, 100)
    QUEUE_SIZE.set(size)
    time.sleep(random.uniform(0.01, 0.1))
    REQUESTS_TOTAL.labels(method='GET', endpoint='/process', status='200').inc()
    REQUEST_DURATION.labels(method='GET', endpoint='/process').observe(time.time() - start)
    return jsonify({'queue_size': size})


@app.route('/not-found')
def not_found():
    REQUESTS_TOTAL.labels(method='GET', endpoint='/not-found', status='404').inc()
    return jsonify({'error': 'Not Found'}), 404


@app.route('/bad-request')
def bad_request():
    REQUESTS_TOTAL.labels(method='GET', endpoint='/bad-request', status='400').inc()
    return jsonify({'error': 'Bad Request'}), 400


@app.route('/error')
def internal_error():
    start = time.time()
    REQUESTS_TOTAL.labels(method='GET', endpoint='/error', status='500').inc()
    REQUEST_DURATION.labels(method='GET', endpoint='/error').observe(time.time() - start)
    return jsonify({'error': 'Internal Server Error'}), 500


if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
