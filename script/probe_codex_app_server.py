#!/usr/bin/env python3
"""无凭据验证 Codex App Server；仅向本地模拟服务发送固定测试文本。

用法：python3 script/probe_codex_app_server.py --codex /path/to/codex
退出码 0：检查完成且基础纯文本门槛通过；2：尚不满足接入门槛；1：探测失败。
不读取 OneBoard 数据库、不导入登录态、不调用真实模型。
"""
import argparse
import http.server
import json
import os
from pathlib import Path
import queue
import subprocess
import tempfile
import threading
import time


class RPC:
    def __init__(self, executable, root, port):
        config = {
            'model_provider': 'oneboard_probe', 'model': 'oneboard-probe',
            'model_providers.oneboard_probe': {
                'name': 'OneBoard local probe',
                'base_url': f'http://127.0.0.1:{port}/v1',
                'wire_api': 'responses', 'requires_openai_auth': False,
            },
            'cli_auth_credentials_store': 'file',
            'features.shell_tool': False, 'features.unified_exec': False,
            'features.multi_agent': False, 'features.multi_agent_v2': False, 'features.skill_search': False,
            'features.image_generation': False, 'features.view_image': False,
            'features.sleep_tool': False, 'features.tool_suggest': False, 'features.skip_host_skill_discovery': True,
            'web_search': 'disabled', 'apps._default.enabled': False,
        }
        args = [executable, 'app-server']
        for key, value in config.items():
            encoded = ('{' + ','.join(k + '=' + json.dumps(v) for k, v in value.items()) + '}'
                       if isinstance(value, dict) else json.dumps(value))
            args.extend(['-c', key + '=' + encoded])
        # 环境白名单不继承 API Key、认证覆盖、代理或桌面运行时连接信息。
        env = {k: v for k, v in os.environ.items() if k in ('PATH', 'HOME', 'TMPDIR', 'LANG')}
        env['CODEX_HOME'] = root
        self.process = subprocess.Popen(args, cwd=root, env=env, stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                        text=True, bufsize=1)
        self.messages = queue.Queue()
        self.sequence = 0
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()

    def _read(self):
        try:
            for line in self.process.stdout:
                self.messages.put(json.loads(line))
        finally:
            self.messages.put(None)

    def send(self, message):
        self.process.stdin.write(json.dumps(message) + '\n')
        self.process.stdin.flush()

    def wait(self, predicate, timeout=15):
        deadline = time.monotonic() + timeout
        while True:
            message = self.messages.get(timeout=max(0, deadline - time.monotonic()))
            if message is None:
                raise RuntimeError('App Server exited before replying')
            # 不替服务器批准任何请求；纯文本探测出现反向请求直接失败。
            if 'method' in message and 'id' in message:
                self.send({'id': message['id'], 'error': {'code': -32601, 'message': 'Unsupported in text-only probe'}})
                raise RuntimeError('Unexpected server request: ' + message['method'])
            if predicate(message):
                return message

    def call(self, method, params):
        self.sequence += 1
        self.send({'id': self.sequence, 'method': method, 'params': params})
        reply = self.wait(lambda m: m.get('id') == self.sequence)
        if 'error' in reply:
            raise RuntimeError(method + ': ' + json.dumps(reply['error']))
        return reply['result']

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            try:
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait(timeout=3)
        self.reader.join(timeout=1)
        self.process.stdout.close()


def probe(executable):
    requests = queue.Queue()

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            size = int(self.headers.get('Content-Length', '0'))
            if not 0 < size <= 2 * 1024 * 1024:
                self.send_error(413)
                return
            requests.put(json.loads(self.rfile.read(size)))
            self.send_response(200)
            self.send_header('Content-Type', 'text/event-stream')
            self.end_headers()
            events = [
                {'type': 'response.created', 'response': {'id': 'resp_probe', 'object': 'response', 'status': 'in_progress', 'output': []}},
                {'type': 'response.completed', 'response': {'id': 'resp_probe', 'object': 'response', 'status': 'completed', 'output': [],
                    'usage': {'input_tokens': 0, 'output_tokens': 0, 'total_tokens': 0}}},
            ]
            for event in events:
                self.wfile.write(('data: ' + json.dumps(event) + '\n\n').encode())

    with tempfile.TemporaryDirectory(prefix='oneboard-codex-probe-') as root:
        schema = Path(root) / 'schema'
        schema.mkdir()
        # 子进程同样隔离，schema 仅检查接口声明，不传入任何认证数据。
        env = {k: v for k, v in os.environ.items() if k in ('PATH', 'HOME', 'TMPDIR', 'LANG')}
        env['CODEX_HOME'] = root
        subprocess.run([executable, 'app-server', 'generate-json-schema', '--experimental', '--out', str(schema)],
                       cwd=root, env=env, check=True, timeout=30, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        login = json.loads((schema / 'v2/LoginAccountParams.json').read_text())
        token_modes = [x for x in login.get('oneOf', []) if 'chatgptAuthTokens' in x.get('properties', {}).get('type', {}).get('enum', [])]
        token_description = token_modes[0].get('description', '') if token_modes else ''
        server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        rpc = None
        try:
            rpc = RPC(executable, root, server.server_port)
            initialized = rpc.call('initialize', {'clientInfo': {'name': 'oneboard_probe', 'version': '0.1'}, 'capabilities': {'experimentalApi': True}})
            rpc.send({'method': 'initialized'})
            account = rpc.call('account/read', {'refreshToken': False})
            if account.get('account') is not None:
                raise RuntimeError('Unexpected inherited account; refusing to start a turn')
            started = rpc.call('thread/start', {
                'ephemeral': True, 'environments': [], 'runtimeWorkspaceRoots': [],
                'selectedCapabilityRoots': [], 'dynamicTools': [],
                'approvalPolicy': 'never', 'sandbox': 'read-only',
                'baseInstructions': 'Translate the supplied text. Return only the translation.',
                'config': {'skills.config': [{'path': str(p), 'enabled': False} for p in (Path(root) / 'skills').rglob('SKILL.md')]},
            })
            thread_id = started['thread']['id']
            turn = rpc.call('turn/start', {'threadId': thread_id, 'environments': [],
                'input': [{'type': 'text', 'text': 'Translate hello into Chinese.', 'text_elements': []}]})
            request = requests.get(timeout=15)
            done = rpc.wait(lambda m: m.get('method') == 'turn/completed' and
                m.get('params', {}).get('threadId') == thread_id and
                m.get('params', {}).get('turn', {}).get('id') == turn['turn']['id'])
            tool_names = [t.get('name', t.get('type')) for t in request.get('tools', [])]
            has_skills = any('skills_instructions' in json.dumps(i) for i in request.get('input', []))
            checks = {
                'isolated_home': Path(initialized.get('codexHome', '')).resolve() == Path(root).resolve(),
                'account_empty': account.get('account') is None,
                'ephemeral': started['thread'].get('ephemeral') is True,
                'no_project_instructions': started.get('instructionSources') == [],
                'no_workspace_roots': started.get('runtimeWorkspaceRoots') == [],
                'mock_turn_completed': done['params']['turn']['status'] == 'completed',
                'no_execution_tools': set(tool_names).issubset({'request_user_input', 'skills'}),
                'no_skill_instructions': not has_skills,
                'documented_host_token_shape': bool(token_modes),
                'verified_runtime_version': '/0.153.4 ' in initialized.get('userAgent', ''),
            }
            return {'runtime': initialized.get('userAgent'), 'checks': checks,
                    'tool_names': tool_names, 'host_token_description': token_description,
                    'ready_for_account_integration': all(checks.values()),
                    'limitations': 'Local mock only. Residual skills/request_user_input registrations are not general execution tools. Host token mode follows official App Server documentation despite the local schema comment; real account acceptance is separate.'}
        finally:
            if rpc is not None:
                rpc.close()
            server.shutdown()
            server.server_close()
            worker.join(timeout=2)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--codex', required=True, help='Codex executable path')
    args = parser.parse_args()
    try:
        report = probe(str(Path(args.codex).resolve()))
        print(json.dumps(report, ensure_ascii=False, indent=2))
        raise SystemExit(0 if report['ready_for_account_integration'] else 2)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError, queue.Empty) as error:
        print(json.dumps({'probe_failed': type(error).__name__, 'detail': str(error)}, ensure_ascii=False))
        raise SystemExit(1)
