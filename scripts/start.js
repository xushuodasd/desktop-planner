'use strict';

const { spawn } = require('child_process');
const fs = require('fs');
const path = require('path');

const root = path.resolve(__dirname, '..');
const args = [path.join(root, 'app')];
if (process.platform === 'win32') {
  const userData = path.join(root, 'data', 'appdata');
  fs.mkdirSync(userData, { recursive: true });
  args.push('--no-sandbox', `--user-data-dir=${userData}`);
}

const child = spawn(require('electron'), [...args, ...process.argv.slice(2)], {
  cwd: root,
  stdio: 'inherit',
});
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => child.kill(signal));
}
child.on('error', (err) => console.error('[start]', err.message));
child.on('close', (code) => process.exit(code ?? 1));
