import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const projectDir = path.resolve(scriptDir, '..');
const desktopDir = path.resolve(projectDir, '../..');
const harnessWebDir = path.join(desktopDir, 'packages', 'agentos-harness', 'web');
const command = process.platform === 'win32' ? 'pnpm.cmd' : 'pnpm';
const env = {
  ...process.env,
  VITE_BASE_PATH: '/',
  VITE_HARNESS_API_URL: process.env.VITE_HARNESS_API_URL ?? 'http://127.0.0.1:8888/harnesskit',
  VITE_AGENTOS_API_URL: 'http://127.0.0.1:8888',
};

const viteBin = path.join(harnessWebDir, 'node_modules', '.bin', 'vite');
const webPackage = JSON.parse(readFileSync(path.join(harnessWebDir, 'package.json'), 'utf8'));
const missingDependency = Object.keys({ ...webPackage.dependencies, ...webPackage.devDependencies })
  .some((name) => !existsSync(path.join(harnessWebDir, 'node_modules', name, 'package.json')));
if (missingDependency || (!existsSync(viteBin) && !existsSync(`${viteBin}.cmd`))) {
  const install = spawnSync(command, ['install', '--frozen-lockfile', '--package-import-method', 'copy'], {
    cwd: harnessWebDir,
    env,
    stdio: 'inherit',
    shell: process.platform === 'win32',
  });
  if (install.error) throw install.error;
  if (install.status !== 0) process.exit(install.status ?? 1);
}

{
  const args = ['--config.verify-deps-before-run=false', 'run', 'build'];
  const result = spawnSync(command, args, {
    cwd: harnessWebDir,
    env,
    stdio: 'inherit',
    shell: process.platform === 'win32',
  });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    process.exit(result.status ?? 1);
  }
}
