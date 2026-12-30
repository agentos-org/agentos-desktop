import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const scriptDir = dirname(fileURLToPath(import.meta.url));
const projectDir = resolve(scriptDir, '..');
const desktopDir = resolve(projectDir, '../..');
const logoPath = join(
  desktopDir,
  'packages',
  'agentos-harness',
  'web',
  'public',
  'agentos-harness-logo.png',
);
const outputDir = join(projectDir, 'build');
const outputPath = join(outputDir, 'harness-app-icon.svg');

const platform = process.argv[2] ?? process.platform;
if (platform !== 'darwin' && platform !== 'win32') {
  throw new Error('Specify darwin or win32 to generate a Harness desktop icon.');
}

const logo = readFileSync(logoPath).toString('base64');
const canvasSize = 1024;
function createIcon(tileSize, imageSize, viewportSize = canvasSize) {
  const tileInset = (canvasSize - tileSize) / 2;
  const cornerRadius = Math.round(tileSize * 0.215);
  const imageInset = (canvasSize - imageSize) / 2;
  const viewportInset = (canvasSize - viewportSize) / 2;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${canvasSize}" height="${canvasSize}" viewBox="${viewportInset} ${viewportInset} ${viewportSize} ${viewportSize}">
  <defs>
    <clipPath id="app-icon-shape" clipPathUnits="userSpaceOnUse">
      <rect x="${tileInset}" y="${tileInset}" width="${tileSize}" height="${tileSize}" rx="${cornerRadius}" ry="${cornerRadius}" />
    </clipPath>
  </defs>
  <image x="${imageInset}" y="${imageInset}" width="${imageSize}" height="${imageSize}" preserveAspectRatio="none"
    href="data:image/png;base64,${logo}" clip-path="url(#app-icon-shape)" />
</svg>
`;
}

mkdirSync(outputDir, { recursive: true });
const logoScale = platform === 'darwin' ? 1.34 : 1.28;
writeFileSync(outputPath, createIcon(canvasSize, Math.round(canvasSize * logoScale)));
if (platform === 'darwin') {
  const dockTileSize = 842;
  const dockImageSize = 972;
  writeFileSync(join(outputDir, 'harness-dock-icon.svg'), createIcon(dockTileSize, dockImageSize));
  // Desktop provides the launcher tile bounds, so crop only the Dock's outer margin.
  writeFileSync(join(outputDir, 'harness-launcher-icon.svg'), createIcon(dockTileSize, dockImageSize, dockTileSize));
}
console.log(`Created Harness app icon source for ${platform}: ${outputPath}`);
