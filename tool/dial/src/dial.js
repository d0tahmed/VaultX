// The lock on VaultX's lock screen: a round vault door with a combination dial.
//
// Nothing here knows the PIN. The app only says "a key was pressed", and the
// dial turns by a random amount, so watching it reveals nothing.
//
// Frames are drawn only while something moves. A resting lock costs nothing.

import {
  ACESFilmicToneMapping,
  CanvasTexture,
  Color,
  CylinderGeometry,
  DirectionalLight,
  ExtrudeGeometry,
  Group,
  LatheGeometry,
  MathUtils,
  Mesh,
  MeshBasicMaterial,
  MeshPhysicalMaterial,
  MeshStandardMaterial,
  PCFSoftShadowMap,
  PerspectiveCamera,
  PMREMGenerator,
  RingGeometry,
  Scene,
  Shape,
  SRGBColorSpace,
  Vector2,
  WebGLRenderer,
  BackSide,
} from 'three';
import { RoomEnvironment } from 'three/addons/environments/RoomEnvironment.js';

// Share of the view's shorter side that the door fills. The app cuts its hole
// with the same number; see `LockDoor.span` in lock_door.dart.
const DOOR_SPAN = 0.84;
const DOOR = 1; // door radius in scene units
const DEPTH = 0.2;

const THEMES = {
  light: {
    enamel: '#c3c9c2', steel: '#b9bdb9', dial: '#171a19', mark: '#f0f2ee',
    index: '#f2b705', refuse: '#d3331f', key: 2.1, sky: 0.62, shadow: 0.9,
  },
  dark: {
    enamel: '#262d2a', steel: '#7d8580', dial: '#0b0d0c', mark: '#e6eae5',
    index: '#f2b705', refuse: '#ff5a3c', key: 1.9, sky: 0.42, shadow: 1,
  },
};

const host = window.Host;
const query = new URLSearchParams(location.search);
const theme = THEMES[host ? host.theme() : query.get('theme')] ?? THEMES.light;

const canvas = document.querySelector('canvas');
const renderer = new WebGLRenderer({
  canvas, alpha: true, antialias: true, powerPreference: 'low-power',
  preserveDrawingBuffer: query.has('still'),
});
renderer.outputColorSpace = SRGBColorSpace;
renderer.toneMapping = ACESFilmicToneMapping;
renderer.toneMappingExposure = 1.02;
renderer.shadowMap.enabled = true;
renderer.shadowMap.type = PCFSoftShadowMap;

const scene = new Scene();
const camera = new PerspectiveCamera(20, 1, 0.1, 40);

const pmrem = new PMREMGenerator(renderer);
scene.environment = pmrem.fromScene(new RoomEnvironment(), 0.03).texture;
scene.environmentIntensity = theme.sky;
pmrem.dispose();

const sun = new DirectionalLight('#fff6e8', theme.key);
sun.position.set(-2.2, 3.4, 4.2);
sun.castShadow = true;
sun.shadow.mapSize.set(1024, 1024);
sun.shadow.radius = 5;
sun.shadow.intensity = theme.shadow;
Object.assign(sun.shadow.camera, { left: -1.4, right: 1.4, top: 1.4, bottom: -1.4, near: 1, far: 10 });
scene.add(sun);

// ---------------------------------------------------------------- materials

const enamel = new MeshPhysicalMaterial({
  color: theme.enamel, roughness: 0.52, metalness: 0, clearcoat: 0.35, clearcoatRoughness: 0.35,
});
const steel = new MeshStandardMaterial({ color: theme.steel, metalness: 1, roughness: 0.32 });
const brushed = new MeshStandardMaterial({ color: theme.steel, metalness: 1, roughness: 0.46 });
const black = new MeshPhysicalMaterial({
  color: theme.dial, roughness: 0.42, metalness: 0.1, clearcoat: 0.6, clearcoatRoughness: 0.28,
});
const index = new MeshBasicMaterial({ color: theme.index, toneMapped: false });
const indexRest = new Color(theme.index);
const indexRefuse = new Color(theme.refuse);

// ----------------------------------------------------------------- geometry

// Profiles are listed from the axis outwards; reversed, they face the viewer.
const lathe = (points, segments = 128) => {
  const profile = points.map(([r, z]) => new Vector2(r, z)).reverse();
  const geometry = new LatheGeometry(profile, segments);
  geometry.rotateX(Math.PI / 2);
  return geometry;
};

const add = (parent, geometry, material, { cast = true, receive = true } = {}) => {
  const mesh = new Mesh(geometry, material);
  mesh.castShadow = cast;
  mesh.receiveShadow = receive;
  parent.add(mesh);
  return mesh;
};

// The wall of the opening, seen once the door swings away.
const frame = new Group();
scene.add(frame);
const wall = add(frame, new CylinderGeometry(DOOR, DOOR * 0.985, DEPTH * 2.2, 128, 1, true), brushed.clone(), { cast: false });
wall.material.side = BackSide;
wall.rotation.x = Math.PI / 2;
wall.position.z = -DEPTH * 1.1;
frame.visible = false;

// Everything below hangs on the hinge at the left edge.
const hinge = new Group();
hinge.position.x = -DOOR;
scene.add(hinge);
const door = new Group();
door.position.x = DOOR;
hinge.add(door);

// Door slab: enamel face, dark seam around it, steel edge.
add(door, lathe([
  [0, 0], [DOOR * 0.945, 0], [DOOR * 0.962, -0.006], [DOOR * 0.972, -0.02],
]), enamel);
add(door, new RingGeometry(DOOR * 0.968, DOOR, 128), new MeshBasicMaterial({ color: '#0a0c0b', transparent: true, opacity: 0.82 }), { cast: false, receive: false }).position.z = -0.012;
const slab = add(door, new CylinderGeometry(DOOR * 0.97, DOOR * 0.97, DEPTH, 128, 1), brushed);
slab.rotation.x = Math.PI / 2;
slab.position.z = -DEPTH / 2 - 0.022;

// Bolts slide in the gap between door and frame.
const BOLTS = 12;
const bolts = [];
for (let i = 0; i < BOLTS; i++) {
  const arm = new Group();
  arm.rotation.z = ((i + 0.5) / BOLTS) * Math.PI * 2;
  door.add(arm);
  const seat = add(arm, lathe([[0, 0.012], [0.03, 0.012], [0.036, 0.006], [0.036, -0.01]], 40), steel);
  seat.position.set(0, DOOR * 0.855, 0);
  const slot = add(arm, new CylinderGeometry(0.0085, 0.0085, 0.05, 6), black, { cast: false });
  slot.scale.z = 0.25;
  slot.position.set(0, DOOR * 0.855, 0.0125);
  slot.rotation.z = i * 1.7;
  bolts.push({ seat, slot });
}

// Raised steel collar the dial sits in.
const COLLAR = 0.7;
add(door, lathe([
  [COLLAR - 0.075, 0.0], [COLLAR - 0.075, 0.05], [COLLAR - 0.066, 0.058],
  [COLLAR - 0.02, 0.058], [COLLAR - 0.004, 0.046], [COLLAR, 0.0],
], 160), steel);

// The index: the one fixed mark the dial is read against.
const pointer = new Shape();
pointer.moveTo(-0.034, 0.046);
pointer.lineTo(0.034, 0.046);
pointer.lineTo(0.034, 0.012);
pointer.lineTo(0, -0.04);
pointer.lineTo(-0.034, 0.012);
const mark = add(door, new ExtrudeGeometry(pointer, { depth: 0.012, bevelEnabled: true, bevelSize: 0.004, bevelThickness: 0.004, bevelSegments: 2 }), index);
mark.position.set(0, COLLAR - 0.034, 0.054);

// The dial itself.
const dial = new Group();
dial.position.z = 0.012;
door.add(dial);
const RIM = COLLAR - 0.082;
add(dial, lathe([
  [0, 0.05], [RIM * 0.62, 0.05], [RIM * 0.66, 0.047], [RIM * 0.95, 0.018], [RIM, 0.008], [RIM, -0.01],
], 160), black);

// Knurled grip.
const flutes = 28;
const outline = new Shape();
for (let i = 0; i <= flutes * 8; i++) {
  const angle = (i / (flutes * 8)) * Math.PI * 2;
  const radius = 0.232 + 0.0085 * Math.min(1, Math.max(-1, Math.cos(angle * flutes) * 1.9));
  outline[i ? 'lineTo' : 'moveTo'](Math.cos(angle) * radius, Math.sin(angle) * radius);
}
const grip = add(dial, new ExtrudeGeometry(outline, { depth: 0.15, bevelEnabled: true, bevelSize: 0.012, bevelThickness: 0.014, bevelSegments: 3, curveSegments: 8 }), black);
grip.position.z = 0.05;
add(dial, lathe([[0, 0.218], [0.19, 0.218], [0.2, 0.214], [0.206, 0.206]], 96), steel);
add(dial, lathe([[0, 0.2205], [0.155, 0.2205], [0.158, 0.216]], 96), black);

// Engraving, drawn once onto a cone that follows the dial's slope.
async function engrave() {
  const face = new FontFace('Numerals', `url(${NUMERALS})`);
  await face.load();
  document.fonts.add(face);
  const size = 2048, half = size / 2;
  const sheet = document.createElement('canvas');
  sheet.width = sheet.height = size;
  const pen = sheet.getContext('2d');
  pen.translate(half, half);
  pen.strokeStyle = pen.fillStyle = theme.mark;
  pen.textAlign = 'center';
  pen.textBaseline = 'middle';
  for (let i = 0; i < 100; i++) {
    pen.save();
    pen.rotate((i / 100) * Math.PI * 2);
    const long = i % 10 === 0, middle = i % 5 === 0;
    pen.lineWidth = long ? 9 : middle ? 7 : 5;
    pen.beginPath();
    pen.moveTo(0, -half * 0.968);
    pen.lineTo(0, -half * (long ? 0.875 : middle ? 0.9 : 0.925));
    pen.stroke();
    if (long) {
      pen.font = '118px Numerals';
      pen.fillText(String(i), 0, -half * 0.79);
    }
    pen.restore();
  }
  const map = new CanvasTexture(sheet);
  map.colorSpace = SRGBColorSpace;
  map.anisotropy = 8;
  const plate = lathe([[RIM * 0.665, 0.0476], [RIM * 0.95, 0.0186], [RIM * 0.985, 0.0112]], 160);
  const position = plate.attributes.position, uv = plate.attributes.uv;
  for (let i = 0; i < position.count; i++) {
    uv.setXY(i, 0.5 + position.getX(i) / (2 * RIM), 0.5 + position.getY(i) / (2 * RIM));
  }
  const ink = new MeshStandardMaterial({ map, transparent: true, roughness: 0.6, metalness: 0, polygonOffset: true, polygonOffsetFactor: -2 });
  add(dial, plate, ink, { cast: false });
}

// ------------------------------------------------------------------- motion

class Spring {
  constructor(value, stiffness, damping) {
    Object.assign(this, { value, target: value, velocity: 0, stiffness, damping });
  }
  step(dt) {
    const pull = (this.target - this.value) * this.stiffness - this.velocity * this.damping;
    this.velocity += pull * dt;
    this.value += this.velocity * dt;
    if (Math.abs(this.target - this.value) < 1e-4 && Math.abs(this.velocity) < 1e-3) {
      this.value = this.target;
      this.velocity = 0;
      return false;
    }
    return true;
  }
}

const turn = new Spring(0, 190, 19); // dial angle, a little overshoot
const alarm = new Spring(0, 420, 40); // index colour, 0 rest, 1 refused
const still = matchMedia('(prefers-reduced-motion: reduce)').matches;

let direction = 1, working = false, shake = 0, opening = -1, paused = false;
let frameId = 0, last = 0;

const ease = {
  inOut: (t) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2),
  out: (t) => 1 - (1 - t) ** 3,
};
const span = (time, from, length) => MathUtils.clamp((time - from) / length, 0, 1);

function update(dt) {
  let moving = false;
  if (working) {
    turn.target -= dt * 1.5;
    moving = true;
  }
  for (let rest = dt; rest > 0; rest -= 1 / 240) {
    const step = Math.min(rest, 1 / 240);
    moving = turn.step(step) || moving;
    moving = alarm.step(step) || moving;
  }
  let jolt = 0;
  if (shake > 0) {
    shake = Math.max(0, shake - dt / 0.46);
    jolt = Math.sin((1 - shake) * Math.PI * 7) * shake * shake * 0.2;
    moving = true;
  }
  dial.rotation.z = turn.value + jolt;
  index.color.lerpColors(indexRest, indexRefuse, alarm.value);

  if (opening >= 0) {
    opening += dt;
    const draw = ease.out(span(opening, 0, 0.16));
    for (const { seat, slot } of bolts) {
      seat.position.y = slot.position.y = DOOR * (0.855 - 0.05 * draw);
    }
    dial.rotation.z = turn.value + ease.out(span(opening, 0, 0.24)) * 1.1;
    const swing = ease.inOut(span(opening, 0.1, 0.5));
    hinge.rotation.y = -swing * 1.85;
    moving = moving || opening < 0.62;
  }
  return moving;
}

function draw() {
  renderer.render(scene, camera);
}

function loop(now) {
  frameId = 0;
  const dt = last ? Math.min((now - last) / 1000, 0.05) : 1 / 60;
  last = now;
  const moving = update(dt);
  draw();
  if (moving) wake();
  else last = 0;
}

function wake() {
  if (!frameId && !paused) frameId = requestAnimationFrame(loop);
}

function resize() {
  const width = innerWidth, height = innerHeight;
  if (!width || !height) return;
  renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
  renderer.setSize(width, height, false);
  camera.aspect = width / height;
  // Place the camera so the door's face plane fills DOOR_SPAN exactly.
  const shorter = Math.min(width, height);
  const visible = (2 * DOOR * height) / (shorter * DOOR_SPAN);
  camera.position.z = visible / 2 / Math.tan(MathUtils.degToRad(camera.fov / 2));
  camera.updateProjectionMatrix();
  wake();
}

window.dial = {
  press() {
    direction = -direction;
    turn.target = turn.value + direction * (0.35 + Math.random() * 0.75);
    alarm.target = 0;
    wake();
  },
  erase() {
    turn.target = turn.value - direction * 0.22;
    wake();
  },
  work() {
    working = true;
    wake();
  },
  refuse() {
    working = false;
    turn.target = turn.value;
    shake = still ? 0 : 1;
    alarm.target = 1;
    wake();
  },
  open() {
    working = false;
    alarm.target = 0;
    opening = 0;
    frame.visible = true;
    wake();
  },
  rest() {
    working = false;
    opening = -1;
    frame.visible = false;
    hinge.rotation.y = 0;
    for (const { seat, slot } of bolts) seat.position.y = slot.position.y = DOOR * 0.855;
    turn.target = 0;
    alarm.target = 0;
    wake();
  },
  pause() {
    paused = true;
    cancelAnimationFrame(frameId);
    frameId = 0;
  },
  resume() {
    paused = false;
    wake();
  },
  // For the still images and for checking motion outside the app.
  at(seconds) {
    this.pause();
    for (let t = 0; t < seconds; t += 1 / 120) update(1 / 120);
    draw();
  },
};

canvas.addEventListener('webglcontextlost', () => host?.post('gone'));
addEventListener('resize', resize);
engrave().then(() => {
  resize();
  requestAnimationFrame(() => requestAnimationFrame(() => {
    host?.post('ready');
    window.ready = true;
  }));
});
