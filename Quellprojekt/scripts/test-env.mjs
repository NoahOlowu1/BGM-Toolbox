import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { spawn } from 'node:child_process';

const envPath = resolve('.env.test.local');
const envText = await readFile(envPath, 'utf8');
const testEnv = {};

for (const line of envText.split(/\r?\n/)) {
  const trimmed = line.trim();
  if (!trimmed || trimmed.startsWith('#')) continue;
  const separator = trimmed.indexOf('=');
  if (separator < 1) continue;

  const key = trimmed.slice(0, separator).trim();
  if (!['VITE_TEST_ENVIRONMENT', 'VITE_SUPABASE_URL', 'VITE_SUPABASE_ANON_KEY'].includes(key)) continue;
  let value = trimmed.slice(separator + 1).trim();
  if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
    value = value.slice(1, -1);
  }
  testEnv[key] = value;
}

if (testEnv.VITE_TEST_ENVIRONMENT !== 'true') {
  throw new Error('Set VITE_TEST_ENVIRONMENT=true in .env.test.local before starting the test app.');
}
if (!testEnv.VITE_SUPABASE_URL || !testEnv.VITE_SUPABASE_ANON_KEY) {
  throw new Error('Set the test project URL and public anon/publishable key in .env.test.local.');
}
const projectUrl = new URL(testEnv.VITE_SUPABASE_URL);
if (!['http:', 'https:'].includes(projectUrl.protocol)) {
  throw new Error('VITE_SUPABASE_URL must use HTTP or HTTPS.');
}

const [target, ...args] = process.argv.slice(2);
const binaries = {
  vite: resolve('node_modules/vite/bin/vite.js'),
  tauri: resolve('node_modules/@tauri-apps/cli/tauri.js'),
};
if (!target || !binaries[target]) {
  throw new Error('Choose a supported test command: vite or tauri.');
}

const child = spawn(process.execPath, [binaries[target], ...args], {
  env: { ...process.env, ...testEnv },
  stdio: 'inherit',
});
child.on('error', (error) => {
  console.error(`Could not start the test app: ${error.message}`);
  process.exitCode = 1;
});
child.on('exit', (code, signal) => {
  process.exitCode = code ?? (signal ? 1 : 0);
});
