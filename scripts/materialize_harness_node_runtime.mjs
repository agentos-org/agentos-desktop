#!/usr/bin/env node

import {
  cpSync,
  existsSync,
  lstatSync,
  readFileSync,
  readdirSync,
  realpathSync,
  rmSync,
} from 'node:fs';
import { spawnSync } from 'node:child_process';
import { dirname, join, relative, resolve, sep } from 'node:path';

const sourceRoot = resolve(process.argv[2] ?? '');
const runtimeRoot = resolve(process.argv[3] ?? '');
const upstreamMaterializer = resolve(process.argv[4] ?? '');
const nodeModules = join(runtimeRoot, 'node_modules');

if (!existsSync(join(sourceRoot, 'apps', 'cli', 'package.json'))) {
  throw new Error(`DeepSeek Harness source is incomplete: ${sourceRoot}`);
}
if (!existsSync(nodeModules)) {
  throw new Error(`DeepSeek runtime has no node_modules: ${nodeModules}`);
}

function packageIndex() {
  const packages = new Map();
  const ignored = new Set(['.git', '.turbo', '.cache', 'build', 'dist', 'node_modules', 'target']);
  const pending = [sourceRoot];

  while (pending.length > 0) {
    const directory = pending.pop();
    let entries;
    try {
      entries = readdirSync(directory, { withFileTypes: true });
    } catch {
      continue;
    }

    const packageJson = join(directory, 'package.json');
    if (existsSync(packageJson)) {
      try {
        const name = JSON.parse(readFileSync(packageJson, 'utf8')).name;
        if (typeof name === 'string' && name.length > 0 && !packages.has(name)) {
          packages.set(name, directory);
        }
      } catch {
        // Ignore malformed package files and let the package manager report them.
      }
    }

    for (const entry of entries) {
      if (entry.isDirectory() && !ignored.has(entry.name)) {
        pending.push(join(directory, entry.name));
      }
    }
  }
  return packages;
}

function packageNameFromLink(link) {
  const parts = resolve(link).split(sep);
  const moduleIndex = parts.lastIndexOf('node_modules');
  if (moduleIndex < 0) return undefined;
  const relativeParts = parts.slice(moduleIndex + 1);
  if (relativeParts.length === 0 || relativeParts[0] === '.bin') return undefined;
  return relativeParts[0].startsWith('@')
    ? relativeParts.slice(0, 2).join('/')
    : relativeParts[0];
}

function findBrokenWorkspaceLink(directory) {
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const candidate = join(directory, entry.name);
    const metadata = lstatSync(candidate);
    if (metadata.isSymbolicLink()) {
      const relativePath = relative(nodeModules, candidate).split(sep);
      if (relativePath.includes('.bin')) continue;
      let target;
      try {
        target = realpathSync(candidate);
      } catch {
        return candidate;
      }
      if (!target.startsWith(`${nodeModules}${sep}`) && !existsSync(target)) {
        return candidate;
      }
      continue;
    }
    if (metadata.isDirectory()) {
      const nested = findBrokenWorkspaceLink(candidate);
      if (nested) return nested;
    }
  }
  return undefined;
}

function copyPackage(source, destination) {
  const nestedNodeModules = join(source, 'node_modules');
  rmSync(destination, { recursive: true, force: true });
  cpSync(source, destination, {
    recursive: true,
    dereference: true,
    filter: (candidate) => {
      if (candidate === source) return true;
      const childPath = relative(source, candidate);
      return !childPath.split(sep).some((part) => part === 'node_modules' || part === '.git')
        && candidate !== nestedNodeModules;
    },
  });
}

const packages = packageIndex();
// The base bundle loads the DeepSeek adapter through a required peer of its
// account/API-key plugins. `pnpm deploy --prod` can omit that peer because it
// is only a CLI devDependency, leaving ACP initialization seemingly healthy
// while session/new fails. Materialize it explicitly for the shipped engine.
for (const name of ['@deepseek-ai/dsh-llm-deepseek']) {
  const destination = join(nodeModules, name);
  if (existsSync(destination)) continue;
  const source = packages.get(name);
  if (!source || !existsSync(join(source, 'lib', 'index.js'))) {
    throw new Error(`DeepSeek runtime requires the built workspace package ${name}`);
  }
  copyPackage(source, destination);
}
let repaired = 0;
for (;;) {
  const brokenLink = findBrokenWorkspaceLink(nodeModules);
  if (!brokenLink) break;
  const packageName = packageNameFromLink(brokenLink);
  const source = packageName ? packages.get(packageName) : undefined;
  if (!source) {
    throw new Error(`No source workspace package found for broken runtime link: ${brokenLink}`);
  }
  copyPackage(source, brokenLink);
  repaired += 1;
}

console.log(`Repaired ${repaired} broken DeepSeek workspace link(s)`);
const result = spawnSync(process.execPath, [upstreamMaterializer, runtimeRoot], { stdio: 'inherit' });
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;
