import json
import random
import time
import uuid
from datetime import datetime, timezone

from flask import Flask, jsonify

app = Flask(__name__)

import logging as _logging
_logging.getLogger('werkzeug').disabled = True


def log(level, message, **fields):
    record = {
        '@timestamp': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.') +
                      f'{datetime.now(timezone.utc).microsecond // 1000:03d}Z',
        'level': level,
        'message': message,
        **fields,
    }
    print(json.dumps(record), flush=True)


@app.route('/health')
def health():
    return jsonify({'status': 'ok'})


@app.route('/')
def index():
    req_id = str(uuid.uuid4())
    start = time.time()
    duration_ms = round((time.time() - start) * 1000, 2)
    log('INFO', 'GET / 200',
        request_id=req_id, method='GET', path='/', status_code=200,
        duration_ms=duration_ms, action='index')
    return jsonify({'message': 'OK', 'version': '1.0.0'})


@app.route('/process')
def process():
    req_id = str(uuid.uuid4())
    start = time.time()
    job_id = f'job-{uuid.uuid4().hex[:8]}'
    time.sleep(random.uniform(0.01, 0.15))
    duration_ms = round((time.time() - start) * 1000, 2)
    log('INFO', f'GET /process 200',
        request_id=req_id, method='GET', path='/process', status_code=200,
        duration_ms=duration_ms, action='process_job', job_id=job_id)
    return jsonify({'job_id': job_id, 'status': 'processed'})


@app.route('/not-found')
def not_found_route():
    req_id = str(uuid.uuid4())
    start = time.time()
    duration_ms = round((time.time() - start) * 1000, 2)
    log('WARNING', 'GET /not-found 404',
        request_id=req_id, method='GET', path='/not-found', status_code=404,
        duration_ms=duration_ms, action='resource_lookup', error='resource_not_found')
    return jsonify({'error': 'Not Found'}), 404


@app.route('/bad-request')
def bad_request_route():
    req_id = str(uuid.uuid4())
    start = time.time()
    duration_ms = round((time.time() - start) * 1000, 2)
    log('WARNING', 'GET /bad-request 400',
        request_id=req_id, method='GET', path='/bad-request', status_code=400,
        duration_ms=duration_ms, action='validate_input', error='invalid_parameters')
    return jsonify({'error': 'Bad Request'}), 400


@app.route('/error')
def internal_error():
    req_id = str(uuid.uuid4())
    start = time.time()
    duration_ms = round((time.time() - start) * 1000, 2)
    log('ERROR', 'GET /error 500',
        request_id=req_id, method='GET', path='/error', status_code=500,
        duration_ms=duration_ms, action='process_request',
        error_type='RuntimeError', error_details='Simulated internal error')
    return jsonify({'error': 'Internal Server Error'}), 500


if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
