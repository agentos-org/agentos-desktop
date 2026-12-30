import { execFileSync, spawnSync } from 'node:child_process';
import { cpSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const productName = 'AgentOS Harness Preview';
const identifier = 'com.litevar.agentosHarness.panelsPreview';
const projectDir = fileURLToPath(new URL('../', import.meta.url));
const nativeDir = join(projectDir, 'src-vitul');
const targetDir = join(nativeDir, 'target');
const vitul = join(projectDir, 'node_modules', '.bin', 'vitul');
const bundlePath = join('release', 'bundle', 'macos', `${productName}.app`);
const executablePath = join('release', 'agentos-harness-desktop');
const identityDir = join(homedir(), 'Library', 'Application Support', identifier);
const identityPath = join(identityDir, 'preview-signing-identity');
const config = JSON.stringify({
  productName,
  identifier,
  build: { beforeBuildCommand: 'node scripts/build-web.mjs' },
});

function signingIdentity() {
  const output = execFileSync('/usr/bin/security', ['find-identity', '-v', '-p', 'codesigning'], { encoding: 'utf8' });
  const identities = new Set([...output.matchAll(/^\s*\d+\)\s+([A-F0-9]{40})\s+"Apple Development:/gim)]
    .map((match) => match[1].toUpperCase()));

  if (existsSync(identityPath)) {
    const pinned = readFileSync(identityPath, 'utf8').trim();
    if (!identities.has(pinned)) {
      throw new Error('The pinned Apple Development signing identity is unavailable in the keychain.');
    }
    return pinned;
  }

  if (identities.size !== 1) {
    throw new Error(`Expected one available Apple Development signing identity, found ${identities.size}.`);
  }
  const [identity] = identities;
  mkdirSync(identityDir, { recursive: true, mode: 0o700 });
  writeFileSync(identityPath, `${identity}\n`, { flag: 'wx', mode: 0o600 });
  return identity;
}

function run(command, args, env = process.env) {
  const result = spawnSync(command, args, { cwd: projectDir, env, stdio: 'inherit' });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`${basename(command)} failed (${result.signal || result.status}).`);
}

function publishBundle(stagedApp, appPath, stagingDir) {
  const previousApp = join(stagingDir, 'previous.app');
  mkdirSync(dirname(appPath), { recursive: true });
  if (existsSync(appPath)) renameSync(appPath, previousApp);
  try {
    renameSync(stagedApp, appPath);
  } catch (error) {
    if (!existsSync(appPath) && existsSync(previousApp)) renameSync(previousApp, appPath);
    throw error;
  }
}

try {
  if (process.platform !== 'darwin') throw new Error('The Harness preview bundle requires macOS.');
  const identity = signingIdentity();
  const env = {
    ...process.env,
    TAURI_APP_PATH: nativeDir,
    CARGO_TARGET_DIR: targetDir,
    VITE_HARNESS_BUNDLED_PREVIEW: process.env.VITE_HARNESS_API_URL ? '0' : '1',
  };
  run(vitul, ['build', '--no-bundle', '--ci', '--config', config, '--', '--locked'], env);

  // Sign and verify the bundle in staging before publishing it over the last build.
  const stagingDir = mkdtempSync(join(targetDir, '.preview-'));
  const stagedApp = join(stagingDir, bundlePath);
  try {
    const stagedExecutable = join(stagingDir, executablePath);
    mkdirSync(dirname(stagedExecutable), { recursive: true });
    copyFileSync(join(targetDir, executablePath), stagedExecutable);
    run(vitul, ['bundle', '--bundles', 'app', '--no-sign', '--ci', '--config', config], {
      ...env,
      CARGO_TARGET_DIR: stagingDir,
    });
    if (env.VITE_HARNESS_BUNDLED_PREVIEW === '1') {
      const serverDir = join(projectDir, '../../packages/agentos-harness/web/server');
      const output = join(stagingDir, 'server');
      execFileSync('dart', ['build', 'cli', '--target', 'bin/server.dart', '--output', output], {
        cwd: serverDir, stdio: 'inherit',
      });
      const host = join(stagedApp, 'Contents/Resources/preview-host');
      cpSync(join(output, 'bundle'), host, { recursive: true });
      for (const file of ['lib/libsqlite3.dylib', 'bin/server']) {
        const flags = file === 'bin/server' ? ['--entitlements', join(projectDir, 'scripts/preview-host.entitlements')] : [];
        run('/usr/bin/codesign', ['--force', '--sign', identity, '--timestamp=none', '--options', 'runtime', ...flags, join(host, file)]);
      }
    }
    run('/usr/bin/codesign', ['--force', '--sign', identity, '--timestamp=none', '--options', 'runtime', stagedApp]);
    run('/usr/bin/codesign', ['--verify', '--deep', '--strict', stagedApp]);
    const requirement = `anchor apple generic and identifier "${identifier}" and certificate leaf = H"${identity}"`;
    run('/usr/bin/codesign', ['--verify', '--strict', '-R', `=${requirement}`, stagedApp]);

    const appPath = join(targetDir, bundlePath);
    publishBundle(stagedApp, appPath, stagingDir);
    console.log(`Signed ${appPath}`);
  } finally {
    rmSync(stagingDir, { recursive: true, force: true });
  }
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
