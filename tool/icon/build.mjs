// Draws the launcher icon once and writes it as Android vector drawables and
// as an SVG. Run with: node tool/icon/build.mjs
import { mkdir, writeFile } from 'node:fs/promises';

const root = new URL('../../', import.meta.url);
const C = 54; // centre of the 108-unit canvas; the outer 21 units may be cut off

const SCALE = 0.88; // leaves a margin inside round and squircle masks

const at = (angle, radius) => {
  const a = ((angle - 90) * Math.PI) / 180;
  return `${(C + radius * Math.cos(a)).toFixed(2)},${(C + radius * Math.sin(a)).toFixed(2)}`;
};
const disc = (r) => `M${C - r},${C} a${r},${r} 0 1,0 ${2 * r},0 a${r},${r} 0 1,0 ${-2 * r},0 Z`;
const ticks = (every, skip, from, to) => {
  let path = '';
  for (let i = 0; i < 40; i += every) {
    if (skip && i % skip === 0) continue;
    path += `M${at(i * 9, from)} L${at(i * 9, to)} `;
  }
  return path.trim();
};
const grip = () => {
  const flutes = 16;
  let path = '';
  for (let i = 0; i < flutes; i++) {
    const step = 360 / flutes, a = i * step;
    path += `${i ? 'L' : 'M'}${at(a - step * 0.3, 11.6)} L${at(a + step * 0.3, 11.6)} L${at(a + step * 0.5, 10.4)} `;
  }
  return `${path}Z`;
};
// The index: flat top, pointing down onto the dial.
const index = 'M49.4,19 L58.6,19 L58.6,27 L54,32.4 L49.4,27 Z';

const colour = [
  { fill: '#8D948F', d: disc(32.4) },
  { fill: '#E3E7E2', d: disc(31.4) },
  { fill: '#1B1E1D', d: disc(28.6) },
  { stroke: '#F0F2EE', width: 1.5, d: ticks(4, 0, 26.2, 19.8) },
  { stroke: '#9AA39D', width: 1, d: ticks(1, 4, 26.2, 22.8) },
  { fill: '#3A3F3C', d: grip() },
  { fill: '#0F1211', d: disc(7.4) },
  { fill: '#F2B705', d: index },
];
// One tint only: the system colours it to match the user's wallpaper.
const mono = [
  { stroke: '#000000', width: 2.4, d: disc(30.6) },
  { stroke: '#000000', width: 2, d: ticks(4, 0, 25.6, 19.6).replace(/^M\S+ L\S+ /, '') },
  { fill: '#000000', d: grip() },
  { fill: '#000000', d: 'M49.6,25.6 L58.4,25.6 L58.4,31 L54,36 L49.6,31 Z' },
];

const vector = (layers) => `<?xml version="1.0" encoding="utf-8"?>
<!-- Written by tool/icon/build.mjs -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
  <group android:pivotX="54" android:pivotY="54" android:scaleX="${SCALE}" android:scaleY="${SCALE}">
${layers.map(({ fill, stroke, width, d }) => `    <path
        ${fill ? `android:fillColor="${fill}"` : `android:strokeColor="${stroke}"
        android:strokeWidth="${width}"`}
        android:pathData="${d}" />`).join('\n')}
  </group>
</vector>
`;

const svg = (layers, { ground, crop = 18, radius = 0 }) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${crop} ${crop} ${108 - 2 * crop} ${108 - 2 * crop}">
<rect x="${crop}" y="${crop}" width="${108 - 2 * crop}" height="${108 - 2 * crop}" rx="${radius}" fill="${ground}"/>
<g transform="translate(54 54) scale(${SCALE}) translate(-54 -54)">
${layers.map(({ fill, stroke, width, d }) => `<path d="${d}" fill="${fill ?? 'none'}"${stroke ? ` stroke="${stroke}" stroke-width="${width}"` : ''}/>`).join('\n')}
</g>
</svg>
`;

const drawable = new URL('android/app/src/main/res/drawable/', root);
await mkdir(drawable, { recursive: true });
await writeFile(new URL('ic_launcher_foreground.xml', drawable), vector(colour));
await writeFile(new URL('ic_launcher_monochrome.xml', drawable), vector(mono));
await writeFile(new URL('assets/icon.svg', root), svg(colour, { ground: '#C9CEC8', radius: 16 }));
// Stores want a square PNG without transparency; render this one at 512 px.
await writeFile(new URL('tool/icon/square.svg', root), svg(colour, { ground: '#C9CEC8' }));
