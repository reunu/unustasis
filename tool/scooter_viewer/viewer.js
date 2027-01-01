// 3D scooter viewer, bundled into assets/scooter_3d/viewer.js (see build.sh).
//
// Flutter describes what the scooter is doing (`window.scooter.set`) and this
// file turns that into poses and lamps. Frames are only drawn while something
// moves; an idle scooter costs no GPU time.
import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { RGBELoader } from 'three/examples/jsm/loaders/RGBELoader.js';
import { createContactShadow } from './contact_shadow.js';
import { buildWinter, createWings } from './seasonal.js';

const DEG = Math.PI / 180;
const VARIANTS = ['black', 'white', 'green', 'gray', 'orange', 'red', 'blue', 'eclipse', 'idioteque', 'hover'];
// How bright the front indicators are, lens, halo and spill, next to the rear.
const FRONT_BLINKER = 0.7;
// Halos that lie in the plane of their lamp: turned away, they narrow and fade
// with it. Left facing the viewer, they hang in the air beside the scooter.
const FLAT_HALOS = /^Glow_(DRL|Main_Beam|Plate)/;
const FRONT_SPILL = /^Spill_(L|R|Fender_L|Fender_R)$/;
// How strongly the orange indicator spill shows on each paint.
const SPILL_ON_PAINT = { black: 0.35, green: 0.55, gray: 0.75, red: 0.7, blue: 0.6, eclipse: 0.4 };
// A 'custom' paint takes any colour, the scene's `paintColor`. It is kept out of
// the tone mapping, which would dull it, and dimmed so that the lit panels come
// out close to that colour. Glossy adds a clear coat, matte has none.
const CUSTOM_LEVEL = 0.8;
const CUSTOM_FINISH = {
  matte: { roughness: 0.75, clearcoat: 0 },
  glossy: { roughness: 0.18, clearcoat: 1, clearcoatRoughness: 0.02 },
};
// A custom paint darker than this takes the white logos.
const WHITE_LOGOS_BELOW = 0.1;

const FRONT = { yaw: 0, elevation: 6 * DEG, width: 0.9 };
const REAR_QUARTER = { yaw: -145 * DEG, elevation: 33 * DEG, width: 0.92 };
const FILL_HEIGHT = 0.9;
// Where the scooter is only on show, as in onboarding, it gets more air above
// and below. Seen from the side its width sets the size, so this only shrinks
// it head-on and from behind.
const SHOWCASE_HEIGHT = 0.76;
const FOV = 20;
// How much the zoom holds back from swinging over a turn, see frameCamera.
const SWING_COST = 0.3;
// The highest the user can raise the view, just short of straight down, and how
// far up it has to go before the view no longer tips with a parked scooter.
const TOP_VIEW = 89 * DEG;
// Dragging: how far the scooter lags behind the finger, how long a flick keeps
// it going, and the fastest a flick can spin it (radians a second).
const WEIGHT_SECONDS = 0.09;
const COAST_SECONDS = 0.22;
const MAX_FLICK = 5;
const LEVEL_OUT = 40 * DEG;
const UP = new THREE.Vector3(0, 1, 0);
const FORWARD = new THREE.Vector3(0, 0, 1);
const SEAT_OPEN = 75 * DEG;
const KICKSTAND_FOLD = 98.67 * DEG; // positive folds it up and back
const STEERING_LOCK = 40 * DEG; // the handlebar locks turned to the left
const STAND_MS = 450;
const BATTERY_LIFT = 0.17;
const WHEEL_RADIUS = 0.114;
// How fast the wheels turn while driving, in turns a second. A gentle roll, far
// below road speed.
const WHEEL_TURNS = 0.25;
// The indicators flash as the scooter's own do: one pulse of BLINK_ON_MS every
// BLINK_MS, along the curve its LED driver plays.
const BLINK_MS = 800;
const BLINK_ON_MS = 504;
const BLINK_CURVE = [0, 0.48, 0.71, 0.85, 1, 0.86, 0.72, 0.51, 0];
const ROLL_IN_MS = 1700;
const TURN_SECONDS = 24; // one turn of the turntable
const WIPE_MS = 2000; // a new paint sweeping up the scooter
const WIPE_SOFT = 0.11; // how far above and below the sweep the two paints mix
// The hover model: how far it bobs and how long one bob takes.
const BOB = 0.011;
const BOB_SECONDS = 3.2;
// The searching ghost: how long a ripple takes to pass a point, and how far one
// is from the next (1 unit is 2 m).
const RIPPLE_SECONDS = 2.2;
const RIPPLE_LENGTH = 0.55;
// How much of the way the view follows the scooter onto its stand.
const LEAN_CENTRING = 0.85;

const ease = {
  linear: (t) => t,
  out: (t) => 1 - Math.pow(1 - t, 3),
  inOut: (t) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2),
  // Gentler than inOut: the middle does not rush past.
  sine: (t) => 0.5 - 0.5 * Math.cos(Math.PI * t),
  // At full speed from the first frame, easing only into the end.
  away: (t) => Math.sin((Math.PI / 2) * t),
  // Falls onto the stand, then settles with a small rebound.
  drop: (t) => (t < 0.75 ? Math.pow(t / 0.75, 2) : 1 - 0.07 * Math.sin((Math.PI * (t - 0.75)) / 0.25)),
};

function post(type, data) {
  const message = JSON.stringify({ type, ...data });
  if (window.ScooterHost) window.ScooterHost.postMessage(message);
}

// ---- tweened values --------------------------------------------------------

class Value {
  constructor(value) {
    this.initial = value;
    this.reset();
  }

  reset() {
    this.value = this.initial;
    this.target = this.initial;
    this.tween = null;
  }

  // Retargets only when the target changes, so repeated state updates (a
  // blinking indicator, say) never restart a movement that is under way.
  to(target, ms, { delay = 0, curve = ease.linear } = {}) {
    if (target === this.target) return;
    this.target = target;
    if (ms <= 0 && delay <= 0) {
      this.value = target;
      this.tween = null;
      return;
    }
    // Timed from the first frame that shows it: nothing may play out unseen
    // while the page is still off screen.
    this.tween = { from: this.value, start: null, delay, ms: Math.max(ms, 1), curve };
  }

  step(now) {
    const t = this.tween;
    if (!t) return;
    if (t.start === null) t.start = now + t.delay;
    if (now < t.start) return;
    const progress = Math.min(1, (now - t.start) / t.ms);
    this.value = t.from + (this.target - t.from) * t.curve(progress);
    if (progress >= 1) {
      this.value = this.target;
      this.tween = null;
    }
  }
}

const values = {
  presence: new Value(0), // 0 ghost shell, 1 solid
  ripple: new Value(0), // how strongly the searching ghost ripples
  lean: new Value(0), // 0 upright, 1 on the stand
  stand: new Value(1), // 0 down, 1 folded
  steer: new Value(0), // 0 straight, 1 turned to where the handlebar locks
  seat: new Value(0),
  view: new Value(0), // 0 front, 1 rear quarter
  battery1: new Value(0),
  battery2: new Value(0),
  drl: new Value(0),
  beam: new Value(0),
  tail: new Value(0),
  blinkL: new Value(0),
  blinkR: new Value(0),
  userYaw: new Value(0),
  userPitch: new Value(0), // how far the user has raised or lowered the view
  roll: new Value(0), // 1 off to the side, 0 arrived
  side: new Value(0), // 1 shown from the side, as it rolls in
  spin: new Value(0), // turntable angle
  pace: new Value(1), // how fast the turntable runs, 0 stopped, 1 full speed
  drive: new Value(0), // how fast the wheels turn, 0 stopped, 1 driving
  wipe: new Value(1), // 0 old paint, 1 new paint
  hover: new Value(1), // the hover model: 0 landed, 1 floating
  winter: new Value(0), // snow and Christmas lights
  xmas: new Value(0), // how brightly the Christmas lights glow
  wings: new Value(0), // bat wings
};

// ---- renderer --------------------------------------------------------------

// AgX as three.js has it, plus the fit to Blender that the model was tuned
// with.
function installToneMapping() {
  const chunk = THREE.ShaderChunk.tonemapping_pars_fragment;
  const start = chunk.indexOf('vec3 AgXToneMapping(');
  const end = chunk.indexOf('\n}', start) + 2;
  const fitted = chunk
    .slice(start, end)
    .replace('vec3 AgXToneMapping(', 'vec3 CustomToneMapping(')
    .replace(
      'color = agxDefaultContrastApprox( color );',
      `color = agxDefaultContrastApprox( color );
      color = pow( max( color * 0.893 + 0.099, vec3( 0.0 ) ), vec3( 1.523 ) );
      color = mix( vec3( dot( color, vec3( 0.2126, 0.7152, 0.0722 ) ) ), color, 1.059 );`,
    );
  THREE.ShaderChunk.tonemapping_pars_fragment = chunk.replace(
    'vec3 CustomToneMapping( vec3 color ) { return color; }',
    fitted,
  );
}

installToneMapping();

function createRenderer() {
  try {
    return new THREE.WebGLRenderer({ antialias: true, alpha: true, powerPreference: 'low-power' });
  } catch (error) {
    post('error', { message: String(error) });
    throw error;
  }
}

const renderer = createRenderer();
renderer.setClearColor(0x000000, 0);
renderer.toneMapping = THREE.CustomToneMapping;
renderer.toneMappingExposure = 1.344;
const canvas = renderer.domElement;
document.body.appendChild(canvas);
canvas.addEventListener('webglcontextlost', () => post('lost'));

const scene = new THREE.Scene();
const camera = new THREE.PerspectiveCamera(FOV, 1, 0.05, 50);

const turntable = new THREE.Group(); // yaw
const leaner = new THREE.Group(); // roll onto the kickstand
turntable.add(leaner);
scene.add(turntable);

// ---- state -----------------------------------------------------------------

let state = null;
let model = null;
let frameRequested = false;
let returnTimer = null;
let stepped = null; // time of the last turntable or ripple step
let rippled = 0; // seconds spent rippling
let bobbed = 0; // seconds spent floating
let wheeled = 0; // how far round the wheels have turned while driving
let flash = null; // the indicator pulse under way: which sides, and since when

// Tells the app once the scooter is on screen, so that it can take away the
// still image it shows until then.
const REVEAL_MS = 200; // the app fades the still image out over the same time
let announced = false;
let paintsReady = false;

function announce() {
  if (announced || !state || window.innerWidth <= 1) return;
  announced = true;
  // Two frames on, it has been painted.
  requestAnimationFrame(() => requestAnimationFrame(() => {
    if (!announced) return;
    post('drawn');
    if (!paintsReady) setTimeout(readyPaints, 300);
    paintsReady = true;
  }));
}

// The app keeps the canvas clear until it starts fading the still image out,
// so that the two cross-fade over the same time and never add up.
function reveal() {
  canvas.style.transition = `opacity ${REVEAL_MS}ms linear`;
  canvas.style.opacity = '1';
}

function requestFrame() {
  if (frameRequested || !model) return;
  frameRequested = true;
  requestAnimationFrame(frame);
}

function frame(now) {
  frameRequested = false;
  let moving = false;
  for (const v of Object.values(values)) {
    v.step(now);
    if (v.tween) moving = true;
  }
  if (follow(now)) moving = true;
  const blinking = blink(now);

  // The turntable, the wheels, the bobbing and the ripple run for as long as
  // they are wanted. The turntable gets every frame the screen has, as a turn
  // by hand does; less shows. The others make do with fewer.
  const spinning = !!state?.spin && !state.reduceMotion && values.roll.value === 0;
  const rippling = values.ripple.value > 0 || values.ripple.target > 0;
  const bobbing = state?.paint === 'hover' && state.presence === 'solid' && !state.reduceMotion
    && (values.hover.value > 0 || values.hover.target > 0);
  const driving = state?.paint !== 'hover' && (values.drive.value > 0 || values.drive.target > 0);
  const running = spinning || rippling || bobbing || driving || blinking;
  if (running) {
    const elapsed = stepped === null ? 0 : now - stepped;
    // The least time between frames: about 60 and 30 a second.
    const rest = spinning ? 0 : bobbing || driving || blinking ? 15 : 30;
    if (!moving && stepped !== null && elapsed < rest) return requestFrame();
    stepped = now;
    const seconds = Math.min(elapsed, 100) / 1000;
    if (spinning) {
      // From the side it rolled in on, round to the front.
      values.spin.value -= values.pace.value * seconds * ((2 * Math.PI) / TURN_SECONDS);
      values.spin.target = values.spin.value;
    }
    if (rippling) rippled += seconds;
    if (bobbing) bobbed += seconds;
    if (driving) wheeled = (wheeled + values.drive.value * seconds * WHEEL_TURNS * 2 * Math.PI) % (2 * Math.PI);
  } else {
    stepped = null;
    rippled = 0;
    bobbed = 0;
  }

  apply();
  renderer.render(scene, camera);
  announce();
  if (values.wipe.value >= 1) endWipe();
  if (moving || running) requestFrame();
}

// Sets the indicators for this frame. A pulse under way always plays out, and
// a change of sides starts a new one, as on the scooter.
function blink(now) {
  const left = state?.presence === 'solid' && !!state.blinkLeft;
  const right = state?.presence === 'solid' && !!state.blinkRight;
  const changed = flash && (flash.left !== left || flash.right !== right);
  if (flash && now - flash.start >= (changed ? BLINK_ON_MS : BLINK_MS)) flash = null;
  if (!flash && (left || right)) flash = { left, right, start: now };
  const at = flash ? ((now - flash.start) / BLINK_ON_MS) * (BLINK_CURVE.length - 1) : Infinity;
  const i = Math.floor(at);
  const level = i < BLINK_CURVE.length - 1 ? THREE.MathUtils.lerp(BLINK_CURVE[i], BLINK_CURVE[i + 1], at - i) : 0;
  values.blinkL.value = flash?.left ? level : 0;
  values.blinkR.value = flash?.right ? level : 0;
  return flash !== null;
}

// ---- model -----------------------------------------------------------------

const ghostMaterial = new THREE.ShaderMaterial({
  transparent: true,
  depthWrite: false,
  // Through a slit in the front, the inside of the far side shows, not nothing.
  side: THREE.DoubleSide,
  forceSinglePass: true,
  uniforms: {
    color: { value: new THREE.Color(0x8899aa) },
    opacity: { value: 1 },
    ripple: { value: 0 }, // 0 still, 1 rippling
    phase: { value: 0 }, // how many ripples have passed
    face: { value: 0.15 }, // how solid a surface seen head-on is
  },
  vertexShader: `
    varying vec3 vNormal;
    varying vec3 vView;
    varying float vAlong;
    void main() {
      vec4 mv = modelViewMatrix * vec4( position, 1.0 );
      vNormal = normalMatrix * normal;
      vView = -mv.xyz;
      // Ripples run from the front wheel up to the tail.
      vec4 world = modelMatrix * vec4( position, 1.0 );
      vAlong = world.y - 0.6 * world.z;
      gl_Position = projectionMatrix * mv;
    }`,
  fragmentShader: `
    uniform vec3 color;
    uniform float opacity;
    uniform float ripple;
    uniform float phase;
    uniform float face;
    varying vec3 vNormal;
    varying vec3 vView;
    varying float vAlong;
    void main() {
      vec3 view = normalize( vView );
      float rim = pow( 1.0 - abs( dot( normalize( vNormal ), view ) ), 1.5 );
      float shell = face + 0.55 * rim;
      float wave = 0.5 + 0.5 * cos( 6.28318 * ( vAlong / ${RIPPLE_LENGTH.toFixed(3)} - phase ) );
      shell *= mix( 1.0, 0.18 + 1.6 * wave * wave, ripple );
      gl_FragColor = vec4( color, shell * opacity );
      #include <colorspace_fragment>
    }`,
});

// The headlight is flat and faces the viewer, which would leave it looking like
// a hole in the shell. It gets more body; everything else is shared.
const lensGhostMaterial = ghostMaterial.clone();
lensGhostMaterial.uniforms = { ...ghostMaterial.uniforms, face: { value: 0.36 } };

// Writes depth only, so that a half transparent scooter shows its front
// surface and not its insides. It runs the ghost's own vertex shader: graphics
// chips may place vertices a hair differently in another one, which punches
// see-through patches into the shell.
const depthMaterial = ghostMaterial.clone();
Object.assign(depthMaterial, { colorWrite: false, depthWrite: true });

// Lets a light's halo be hidden by the scooter, without the bodywork right
// around the lamp cutting into it: for the depth test alone, the halo counts as
// `reach` nearer to the viewer than it is drawn.
function occludable(material, reach) {
  material.depthTest = true;
  material.onBeforeCompile = (shader) => {
    shader.uniforms.reach = { value: reach };
    shader.vertexShader = shader.vertexShader
      .replace('#include <common>', '#include <common>\nuniform float reach;')
      .replace('#include <project_vertex>', `#include <project_vertex>
        vec3 toViewer = normalize( -mvPosition.xyz );
        vec4 nearer = projectionMatrix * vec4( mvPosition.xyz + toViewer * reach, 1.0 );
        gl_Position.z = nearer.z / nearer.w * gl_Position.w;`);
  };
}

// The tail lamp's glow comes modelled as a sheet bent round the tail. Seen at an
// angle its curled ends pile up into hard stripes, so it is drawn flat and
// facing the viewer instead, with a middle as long as the light bar appears and
// a round end on each side (applyGlows stretches it). Its picture fades as the
// modelled one does but has no white-hot core: stretched straight, that would
// cross the curved lamp as a rod. The lamp itself shows the bright line.
const TAIL_GLOW = { bar: 0.12, end: 0.066, height: 0.06, core: 0.2 };

// A round, soft picture with the falloff of the one centred at `u` in `map`,
// level inside the core.
function softRound(map, u) {
  const { width, height } = map.image;
  const strip = document.createElement('canvas');
  strip.width = 1;
  strip.height = height;
  const context = strip.getContext('2d', { willReadFrequently: true });
  context.drawImage(map.image, Math.floor(u * width), 0, 1, height, 0, 0, 1, height);
  const column = context.getImageData(0, 0, 1, height).data;
  const size = 64;
  const data = new Uint8Array(size * size * 4);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const out = Math.hypot(((x + 0.5) / size) * 2 - 1, ((y + 0.5) / size) * 2 - 1);
      const row = Math.round((1 - THREE.MathUtils.clamp(out, TAIL_GLOW.core, 1)) * (height / 2 - 1));
      data.set(column.subarray(row * 4, row * 4 + 4), (y * size + x) * 4);
    }
  }
  const round = new THREE.DataTexture(data, size, size);
  Object.assign(round, { colorSpace: map.colorSpace, magFilter: THREE.LinearFilter, minFilter: THREE.LinearFilter });
  round.needsUpdate = true;
  return round;
}

function flattenTailGlow(mesh) {
  const uv = mesh.geometry.attributes.uv;
  let from = Infinity;
  let to = -Infinity;
  for (let i = 0; i < uv.count; i++) {
    from = Math.min(from, uv.getX(i));
    to = Math.max(to, uv.getX(i));
  }
  mesh.material.map = softRound(mesh.material.map, (from + to) / 2);
  // Four columns (end, bar, bar, end) by three rows.
  const positions = new Float32Array(36);
  const uvs = [];
  const faces = [];
  for (let column = 0; column < 4; column++) {
    for (let row = 0; row < 3; row++) {
      positions[(column * 3 + row) * 3 + 1] = (row - 1) * TAIL_GLOW.height;
      uvs.push([0, 0.5, 0.5, 1][column], 1 - row / 2);
      if (column < 3 && row < 2) {
        const at = column * 3 + row;
        faces.push(at, at + 3, at + 4, at, at + 4, at + 1);
      }
    }
  }
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.BufferAttribute(positions, 3));
  geometry.setAttribute('uv', new THREE.Float32BufferAttribute(uvs, 2));
  geometry.setIndex(faces);
  mesh.geometry = geometry;
  mesh.frustumCulled = false; // its length changes with the view
}

// Gives the flat tail glow the length the light bar has on screen.
function stretchTailGlow(mesh, length) {
  const position = mesh.geometry.attributes.position;
  const half = length / 2;
  const columns = [-half - TAIL_GLOW.end, -half, half, half + TAIL_GLOW.end];
  for (let i = 0; i < position.count; i++) position.setX(i, columns[Math.floor(i / 3)]);
  position.needsUpdate = true;
}

// Directions spread evenly over a sphere.
const DIRECTIONS = Array.from({ length: 96 }, (_, i) => {
  const y = 1 - (2 * (i + 0.5)) / 96;
  const radius = Math.sqrt(1 - y * y);
  const angle = i * Math.PI * (3 - Math.sqrt(5));
  return new THREE.Vector3(Math.cos(angle) * radius, y, Math.sin(angle) * radius);
});

// The vertices that stick out furthest in any direction: a few dozen points
// that bound the part as tightly as all of its thousands would.
function outline(geometry) {
  const position = geometry.attributes.position;
  const vertex = new THREE.Vector3();
  const best = DIRECTIONS.map(() => -Infinity);
  const picked = DIRECTIONS.map(() => 0);
  for (let i = 0; i < position.count; i++) {
    vertex.fromBufferAttribute(position, i);
    for (let d = 0; d < DIRECTIONS.length; d++) {
      const reach = vertex.dot(DIRECTIONS[d]);
      if (reach > best[d]) {
        best[d] = reach;
        picked[d] = i;
      }
    }
  }
  return [...new Set(picked)].map((i) => new THREE.Vector3().fromBufferAttribute(position, i));
}

function nodeOf(object, test) {
  for (let o = object; o; o = o.parent) if (test(o.name)) return o;
  return null;
}

async function buildModel(gltf, environment) {
  const root = gltf.scene;
  const parser = gltf.parser;
  const byName = (name) => root.getObjectByName(name);

  const solids = [];
  const glows = [];
  const spills = [];
  const all = [];
  root.traverse((o) => o.isMesh && all.push(o));
  let hoverGlow = null;

  for (const mesh of all) {
    const glow = nodeOf(mesh, (n) => n.startsWith('Glow_'));
    const spill = nodeOf(mesh, (n) => n.startsWith('Spill'));
    if (glow) {
      mesh.material = mesh.material.clone();
      Object.assign(mesh.material, { transparent: true, depthWrite: false, toneMapped: false });
      const tail = glow.name.startsWith('Glow_Tail');
      if (tail) flattenTailGlow(mesh);
      // The tail lamp sits among parts that stick out past it: with a short
      // reach those cut its glow off in hard edges.
      occludable(mesh.material, tail ? 0.16 : /Blinker|Plate/.test(glow.name) ? 0.05 : 0.11);
      mesh.renderOrder = 10 + (glow.userData.drawOrder || 1);
      mesh.frustumCulled = false;
      glows.push({ node: glow, mesh });
    } else if (spill) {
      mesh.material = mesh.material.clone();
      Object.assign(mesh.material, { transparent: true, depthWrite: false, toneMapped: false });
      mesh.renderOrder = 4;
      spills.push({ node: spill, mesh });
    } else if (mesh.material.name === 'Hover_Glow') {
      hoverGlow = mesh;
    } else {
      solids.push(mesh);
    }
  }

  // The hover parts are scaled away in the file. Measure how far the hover
  // model has to come down to rest on the floor, and leave its light there.
  const hoverParts = byName('Hover_Parts');
  hoverParts.scale.setScalar(1);
  root.updateMatrixWorld(true);
  const lowestHovering = solids
    .filter((mesh) => !nodeOf(mesh, (n) => !!root.getObjectByName(n)?.userData.hideInHover || n === 'Seat_Bin' || n.startsWith('Battery_')))
    .reduce((low, mesh) => Math.min(low, new THREE.Box3().setFromObject(mesh).min.y), Infinity);
  turntable.attach(hoverGlow);
  hoverGlow.material = hoverGlow.material.clone();
  Object.assign(hoverGlow.material, { transparent: true, depthWrite: false });
  hoverGlow.renderOrder = 4;
  hoverGlow.visible = false;
  const hoverGlowOpacity = hoverGlow.material.opacity;

  // Paint variants (KHR_materials_variants).
  for (const mesh of solids) {
    const mappings = mesh.userData.gltfExtensions?.KHR_materials_variants?.mappings;
    if (!mappings) continue;
    const base = mesh.material;
    mesh.userData.paints = VARIANTS.map(() => base);
    for (const mapping of mappings) {
      mesh.material = await parser.getDependency('material', mapping.material);
      parser.assignFinalMaterial(mesh);
      for (const index of mapping.variants) mesh.userData.paints[index] = mesh.material;
    }
    mesh.material = base;
  }

  // Battery meshes get their own materials, so that each can fade alone.
  const batteries = ['Battery_1', 'Battery_2'].map((name) => {
    const node = byName(name);
    const materials = [];
    node.traverse((o) => {
      if (!o.isMesh) return;
      o.material = o.material.clone();
      o.material.transparent = true;
      materials.push(o.material);
    });
    return { node, materials, rest: node.position.clone() };
  });

  // Lamp lenses. Each also gets a copy drawn above the glow pictures.
  const lamps = {};
  const overlays = [];
  for (const mesh of solids) {
    const material = mesh.material;
    const extras = material.userData;
    if (!extras?.litEmissive) continue;
    const prepare = (m) => {
      m.emissive.setRGB(...extras.litEmissive);
      m.emissiveIntensity = 0;
      // envMapIntensity only has an effect with the map set on the material.
      m.envMap = environment;
      return { material: m, color: m.color.clone(), strength: extras.litStrength, flat: extras.litToneMapped === false };
    };
    const name = material.name;
    if (!lamps[name]) lamps[name] = [prepare(material)];
    if (name === 'Tail_Lamp_Tail') continue;
    const copy = material.clone();
    Object.assign(copy, { transparent: true, depthWrite: false });
    const overlay = new THREE.Mesh(mesh.geometry, copy);
    overlay.renderOrder = 20;
    overlay.visible = false;
    mesh.add(overlay);
    const lamp = prepare(copy);
    lamps[name].push(lamp);
    overlays.push({ mesh: overlay, name });
  }

  // Ghost shell and depth pass share the solid geometry and follow its parts.
  const shells = [];
  for (const mesh of solids) {
    const depth = new THREE.Mesh(mesh.geometry, depthMaterial);
    depth.renderOrder = 1;
    const lens = nodeOf(mesh, (n) => n === 'Headlight');
    const ghost = new THREE.Mesh(mesh.geometry, lens ? lensGhostMaterial : ghostMaterial);
    ghost.renderOrder = 3;
    mesh.renderOrder = 2;
    mesh.add(depth, ghost);
    shells.push(depth, ghost);
  }

  const paintable = solids.filter((m) => m.userData.paints);
  const hidden = [];
  root.traverse((o) => o.userData.hideInHover && hidden.push(o));

  // Kickstand: find which way it folds, and how far the scooter leans on it.
  const stand = byName('Kickstand_Pivot');
  const standRest = stand.quaternion.clone();
  const xAxis = new THREE.Vector3(1, 0, 0);
  const foldBy = (angle) => stand.quaternion.copy(standRest).multiply(
    new THREE.Quaternion().setFromAxisAngle(xAxis, angle),
  );
  const standVertices = () => {
    root.updateMatrixWorld(true);
    const points = [];
    byName('Kickstand').traverse((o) => {
      const position = o.isMesh && o.material !== ghostMaterial && o.material !== lensGhostMaterial && o.material !== depthMaterial
        && o.geometry.attributes.position;
      if (!position) return;
      for (let i = 0; i < position.count; i++) {
        points.push(new THREE.Vector3().fromBufferAttribute(position, i).applyMatrix4(o.matrixWorld));
      }
    });
    return points;
  };
  foldBy(0);
  const contact = standVertices()
    .filter((p) => p.x > 0.05)
    .reduce((angle, p) => Math.min(angle, Math.atan2(p.y, p.x)), Infinity);
  const leanAngle = THREE.MathUtils.clamp(contact, 4 * DEG, 16 * DEG);

  const spring = rigSpring(root, byName('Kickstand_Spring'), stand);

  // The outline of every part, for fitting the camera around the scooter.
  const framing = solids.map((mesh) => ({
    node: mesh,
    battery: !!nodeOf(mesh, (n) => n.startsWith('Battery_')),
    points: outline(mesh.geometry),
    // The zoom goes by a wheel as it stands, not as it turns: its furthest
    // points circle, and the view would tremble with them.
    rest: /^Wheel_/.test(mesh.name) ? mesh.quaternion.clone() : null,
  }));

  // The floor is where the tyres end.
  const ground = ['Wheel_Front', 'Wheel_Rear'].reduce(
    (low, name) => Math.min(low, new THREE.Box3().setFromObject(byName(name)).min.y), Infinity,
  );
  const hoverDrop = lowestHovering - ground;
  hoverParts.scale.setScalar(0);
  // Light has no shadow: the see-through parts, like the hover glow, cast none.
  const casters = solids.filter((m) => !m.material.transparent);
  const shadow = createContactShadow(renderer, casters, ground);
  turntable.add(shadow.mesh);

  leaner.add(root);

  const wheels = ['Wheel_Front', 'Wheel_Rear'].map((name) => {
    const node = byName(name);
    return { node, rest: node.quaternion.clone() };
  });

  const seat = byName('Seat');
  const steering = byName('Steering_Pivot');
  return {
    wheels,
    steering, steeringRest: steering.quaternion.clone(),
    root, solids, shells, glows, spills, overlays, lamps, batteries, paintable,
    hidden: [...hidden, spring.node],
    stand, standRest, leanAngle, spring,
    seat, seatRest: seat.quaternion.clone(), seatBin: byName('Seat_Bin'), hoverParts,
    hoverDrop, hoverGlow, hoverGlowOpacity,
    framing, shadow,
  };
}

// The kickstand's spring runs from the frame to the leg. Its ends are the two
// vertices furthest apart; the lower one hooks onto the leg and moves with it,
// and the spring turns and stretches to reach it.
function rigSpring(root, node, stand) {
  root.attach(node);
  node.updateMatrix();
  const rest = node.matrix.clone();
  node.matrixAutoUpdate = false;
  root.updateMatrixWorld(true);
  const points = [];
  const inverse = root.matrixWorld.clone().invert();
  node.traverse((o) => {
    if (!o.isMesh) return;
    const position = o.geometry.attributes.position;
    const matrix = inverse.clone().multiply(o.matrixWorld);
    for (let i = 0; i < position.count; i++) points.push(new THREE.Vector3().fromBufferAttribute(position, i).applyMatrix4(matrix));
  });
  const furthest = (from) => points.reduce((best, p) => (p.distanceToSquared(from) > best.distanceToSquared(from) ? p : best), from);
  const one = furthest(points[0]);
  const two = furthest(one);
  const [upper, lower] = one.y > two.y ? [one, two] : [two, one];
  const standInverse = inverse.clone().multiply(stand.matrixWorld).invert();
  return { node, rest, upper, lower, standInverse };
}

function moveSpring({ root, stand, spring }) {
  root.updateMatrixWorld(true);
  // How far the kickstand has moved from where it was, as the spring sees it.
  const moved = root.matrixWorld.clone().invert().multiply(stand.matrixWorld).multiply(spring.standInverse);
  const before = spring.lower.clone().sub(spring.upper);
  const after = spring.lower.clone().applyMatrix4(moved).sub(spring.upper);
  const stretch = after.length() / before.length();
  const along = new THREE.Quaternion().setFromUnitVectors(before.clone().normalize(), FORWARD);
  const swing = new THREE.Quaternion().setFromUnitVectors(before.normalize(), after.normalize());
  spring.node.matrix.makeTranslation(spring.upper.x, spring.upper.y, spring.upper.z)
    .multiply(new THREE.Matrix4().makeRotationFromQuaternion(swing.multiply(along.clone().invert())))
    .multiply(new THREE.Matrix4().makeScale(1, 1, stretch))
    .multiply(new THREE.Matrix4().makeRotationFromQuaternion(along))
    .multiply(new THREE.Matrix4().makeTranslation(-spring.upper.x, -spring.upper.y, -spring.upper.z))
    .multiply(spring.rest);
  spring.node.matrixWorldNeedsUpdate = true;
}

// ---- per frame -------------------------------------------------------------

const tmpQ = new THREE.Quaternion();
const X = new THREE.Vector3(1, 0, 0);

function apply() {
  const m = model;
  const presence = values.presence.value;
  const hover = state?.paint === 'hover';

  // Poses.
  const view = values.view.value;
  turntable.rotation.y = THREE.MathUtils.lerp(FRONT.yaw, REAR_QUARTER.yaw, view)
    + values.userYaw.value + values.spin.value + (values.side.value * Math.PI) / 2;
  // Rolling in along its own forward axis, wheels turning with the distance.
  const travelled = values.roll.value * Math.max(1.4, camera.aspect);
  leaner.position.z = -travelled;
  // Switched off, the hover model rests on the floor. Floating, it bobs.
  const floating = hover ? values.hover.value : 0;
  const bob = presence >= 1 ? BOB * floating * Math.sin((bobbed / BOB_SECONDS) * 2 * Math.PI) : 0;
  leaner.position.y = hover ? m.hoverDrop * (floating - 1) + bob : 0;
  m.shadow.offset(-travelled);
  m.hoverGlow.visible = hover && floating * presence > 0.001;
  m.hoverGlow.material.opacity = m.hoverGlowOpacity * floating * presence;
  m.hoverGlow.position.z = -travelled;
  for (const wheel of m.wheels) {
    wheel.node.quaternion.copy(wheel.rest).multiply(tmpQ.setFromAxisAngle(X, wheeled - travelled / WHEEL_RADIUS));
  }
  leaner.rotation.z = hover ? 0 : -m.leanAngle * values.lean.value;
  m.stand.quaternion.copy(m.standRest).multiply(
    tmpQ.setFromAxisAngle(X, KICKSTAND_FOLD * values.stand.value),
  );
  m.seat.quaternion.copy(m.seatRest).multiply(tmpQ.setFromAxisAngle(X, SEAT_OPEN * values.seat.value));
  m.steering.quaternion.copy(m.steeringRest).multiply(tmpQ.setFromAxisAngle(UP, STEERING_LOCK * values.steer.value));

  const open = values.seat.value > 0.001;
  m.seatBin.visible = open;
  m.batteries.forEach((battery, i) => {
    const amount = values[i === 0 ? 'battery1' : 'battery2'].value;
    battery.node.visible = open && amount > 0.001;
    battery.node.position.copy(battery.rest).y += (1 - amount) * BATTERY_LIFT;
    for (const material of battery.materials) material.opacity = amount * presence;
  });

  for (const node of m.hidden) node.visible = !hover;
  m.hoverParts.scale.setScalar(hover ? 1 : 0);
  m.hoverParts.visible = hover;

  moveWipe(values.wipe.value);

  // Ghost or solid.
  const solid = presence >= 1;
  const batteryMaterials = new Set(m.batteries.flatMap((b) => b.materials));
  for (const mesh of m.solids) {
    const material = mesh.material;
    material.visible = presence > 0;
    if (batteryMaterials.has(material)) continue;
    const transparent = !solid;
    if (material.userData.solidTransparent === undefined) material.userData.solidTransparent = material.transparent;
    const wanted = transparent || material.userData.solidTransparent;
    if (material.transparent !== wanted) {
      material.transparent = wanted;
      material.needsUpdate = true;
    }
    material.opacity = presence;
  }
  for (const shell of m.shells) shell.visible = !solid;
  ghostMaterial.uniforms.opacity.value = 1 - presence;
  ripple();
  m.shadow.opacity = (state?.dark ? 0.9 : 0.72) * presence;

  // Lamp lenses.
  const level = {
    Headlight_DRL: values.drl.value,
    Headlight_Projector: values.beam.value,
    Tail_Lamp_Tail: values.tail.value,
    Plate_Light_Lens: values.tail.value,
    Indicator_Lens_L: values.blinkL.value * FRONT_BLINKER,
    Indicator_Lens_R: values.blinkR.value * FRONT_BLINKER,
    Tail_Lamp_Blinker_L: values.blinkL.value,
    Tail_Lamp_Blinker_R: values.blinkR.value,
  };
  for (const [name, lamps] of Object.entries(m.lamps)) {
    const value = level[name] * presence;
    for (const lamp of lamps) {
      const material = lamp.material;
      material.emissiveIntensity = lamp.strength * value;
      if (!lamp.flat) continue;
      // Lit indicator lenses are shown as authored: no tone mapping, no
      // reflections, black underneath.
      const toneMapped = value <= 0;
      if (material.toneMapped !== toneMapped) {
        material.toneMapped = toneMapped;
        material.needsUpdate = true;
      }
      material.color.copy(lamp.color).multiplyScalar(1 - value);
      material.envMapIntensity = 1 - value;
    }
  }
  for (const overlay of m.overlays) {
    const value = level[overlay.name] * presence;
    overlay.mesh.visible = value > 0;
    overlay.mesh.material.opacity = value;
  }

  moveSpring(m);
  seasons(presence);
  frameCamera();
  scene.updateMatrixWorld();

  if (presence > 0) bakeShadow(hover);

  applyGlows(presence);
}

// Snow and lights take a while to make. While the scooter is still a ghost,
// which shows neither, that happens a step at a time, after what is on screen.
function makeWinter(presence) {
  const m = model;
  const step = () => {
    if (m.winter) return;
    const seat = m.seat.quaternion.clone();
    const steering = m.steering.quaternion.clone();
    m.seat.quaternion.copy(m.seatRest);
    m.steering.quaternion.copy(m.steeringRest);
    m.building ??= buildWinter(m.root, m.solids, m.steering);
    const { done, value } = m.building.next();
    m.seat.quaternion.copy(seat);
    m.steering.quaternion.copy(steering);
    if (done) m.winter = value;
  };
  if (presence > 0) {
    while (!m.winter) step();
  } else if (!m.waiting) {
    const later = () => {
      m.waiting = setTimeout(() => {
        step();
        if (!m.winter) later();
      }, m.building ? 16 : 600);
    };
    later();
  }
}

// Only made once a season asks for them.
function seasons(presence) {
  const m = model;
  if (!m.winter && values.winter.value > 0) makeWinter(presence);
  m.winter?.update(values.winter.value, presence, values.xmas.value);
  if (!m.wings && values.wings.value > 0) {
    m.wings = createWings(m.root);
    m.framing.push(...m.wings.framing);
  }
  // None on the ghost, and none in the way of the batteries.
  m.wings?.update(values.wings.value * presence * (1 - values.seat.value));
}

function ripple() {
  ghostMaterial.uniforms.ripple.value = values.ripple.value;
  ghostMaterial.uniforms.phase.value = rippled / RIPPLE_SECONDS;
}

// Redraws the floor shadow if the scooter's footprint has changed.
function bakeShadow(hover) {
  const floating = hover ? values.hover.value : 0;
  const pose = [values.lean, values.stand, values.steer].map((v) => v.value.toFixed(3)).join(' ')
    + ` ${hover} ${floating.toFixed(2)}`;
  if (pose === model.shadowPose) return;
  model.shadowPose = pose;
  const yaw = turntable.rotation.y;
  const { y, z } = leaner.position;
  turntable.rotation.y = 0;
  leaner.position.set(0, hover ? model.hoverDrop * (floating - 1) : 0, 0);
  model.shadow.bake(scene);
  turntable.rotation.y = yaw;
  leaner.position.set(0, y, z);
  scene.updateMatrixWorld();
}

const lampLevel = {
  Glow_DRL: 'drl',
  Glow_Main_Beam: 'beam',
  Glow_Tail: 'tail',
  Glow_Plate: 'tail',
  Glow_Indicator_L: 'blinkL',
  Glow_Indicator_R: 'blinkR',
  Glow_Blinker_RL: 'blinkL',
  Glow_Blinker_RR: 'blinkR',
};
const spillLevel = {
  Spill_L: 'blinkL',
  Spill_R: 'blinkR',
  Spill_Fender_L: 'blinkL',
  Spill_Fender_R: 'blinkR',
  Spill_Plate: 'tail',
};

function applyGlows(presence) {
  const dark = !!state?.dark;
  const toCamera = new THREE.Vector3();
  const facing = new THREE.Vector3();
  const position = new THREE.Vector3();
  const parentQ = new THREE.Quaternion();
  const onScreen = new THREE.Vector3();
  const toView = new THREE.Quaternion();
  const squash = new THREE.Matrix4();
  const turn = new THREE.Matrix4();

  for (const { node, mesh } of model.glows) {
    const day = node.name.endsWith('_Day');
    const base = node.name.replace(/_Day$/, '');
    // Some lamps have a second picture for bright surroundings.
    const hasDay = model.glows.some((g) => g.node.name === `${base}_Day`);
    const wanted = !hasDay || day !== dark;
    const strength = base.startsWith('Glow_Indicator') ? FRONT_BLINKER : 1;
    const value = wanted ? values[lampLevel[base]].value * presence * strength : 0;
    node.visible = value > 0.001;
    if (!node.visible) continue;

    const extras = node.userData;
    node.parent.getWorldQuaternion(parentQ);
    node.parent.localToWorld(position.copy(node.position));
    toCamera.copy(camera.position).sub(position).normalize();
    const d = facing.fromArray(extras.facing || [0, 0, 1]).applyQuaternion(parentQ).normalize().dot(toCamera);
    const flat = FLAT_HALOS.test(node.name);
    // The tail glow is gone before the view is side-on, where it would stand
    // out from the bodywork as a tinted pane.
    const fade = flat ? [0.05, 0.65] : base === 'Glow_Tail' ? [0.12, 0.6] : extras.fade || [-0.08, 0.12];
    node.scale.setScalar(extras.shrink > 0 ? Math.max(extras.shrink, d) : 1);
    if (base === 'Glow_Tail') {
      // Laid along the light bar as it appears, facing the viewer.
      onScreen.set(1, 0, 0).applyQuaternion(parentQ).applyQuaternion(toView.copy(camera.quaternion).invert());
      stretchTailGlow(mesh, TAIL_GLOW.bar * Math.hypot(onScreen.x, onScreen.y));
      node.quaternion.copy(parentQ.invert()).multiply(camera.quaternion)
        .multiply(toView.setFromAxisAngle(FORWARD, Math.atan2(onScreen.y, onScreen.x)));
    } else if (extras.billboard) {
      node.quaternion.copy(parentQ.invert()).multiply(camera.quaternion);
    }
    if (flat) {
      // A disc in the lamp's plane, as seen: narrowed along the way it faces.
      // The picture itself stays upright, the plate's being a bar.
      onScreen.copy(facing).applyQuaternion(toView.copy(camera.quaternion).invert());
      const angle = Math.atan2(onScreen.y, onScreen.x);
      node.matrixAutoUpdate = false;
      node.updateMatrix();
      node.matrix
        .multiply(turn.makeRotationZ(angle))
        .multiply(squash.makeScale(THREE.MathUtils.clamp(d, 0.05, 1), 1, 1))
        .multiply(turn.makeRotationZ(-angle));
      node.matrixWorldNeedsUpdate = true;
    }
    mesh.material.opacity = value * THREE.MathUtils.smoothstep(d, fade[0], fade[1]);
  }

  for (const { node, mesh } of model.spills) {
    const plate = node.name === 'Spill_Plate';
    const value = values[spillLevel[node.name]].value * presence;
    const strength = dark ? 1 : plate ? 0 : 0.06;
    const paint = plate ? 1 : spillOnPaint();
    node.scale.setScalar(1);
    mesh.material.opacity = value * strength * paint * (FRONT_SPILL.test(node.name) ? FRONT_BLINKER : 1);
    node.visible = mesh.material.opacity > 0.001;
  }
}

// For a custom paint, the darker it is the less the spill shows.
function spillOnPaint() {
  if (state?.paint !== 'custom') return SPILL_ON_PAINT[state?.paint] ?? 1;
  return THREE.MathUtils.lerp(0.4, 1, Math.min(1, Math.sqrt(luminance(state.paintColor) / 0.7)));
}

// Linear, as the renderer sees the colour: 0 black, 1 white.
function luminance(hex) {
  const { r, g, b } = new THREE.Color(hex);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

// Where the camera looks down from: its usual height, moved by the user's drag.
function viewElevation() {
  const usual = THREE.MathUtils.lerp(FRONT.elevation, REAR_QUARTER.elevation, values.view.value);
  return THREE.MathUtils.clamp(usual + values.userPitch.value, 0, TOP_VIEW);
}

// Fits and centres the scooter as it stands right now, so it is as large as the
// view allows: the camera closes in head-on and backs off as it turns sideways.
//
// The camera also tips over with the scooter onto its stand, staying level. It
// keeps looking at it the way it looks at the upright one, so only the picture
// tilts and nothing hidden behind the front, such as the rear grab bar, peeks
// out from one side.
function frameCamera() {
  const aspect = (canvas.clientWidth || 1) / (canvas.clientHeight || 1);
  const view = values.view.value;
  const elevation = viewElevation();
  const lean = leaner.rotation.z;

  // Everything below is worked out as it sits on the turntable, where turning
  // only moves the camera.
  const offset = leaner.position.z;
  const height = leaner.position.y;
  leaner.position.z = 0;
  // The view fits the hover model both landed and floating, so that it can move
  // between the two while the view holds still.
  const hovering = state?.paint === 'hover';
  leaner.position.y = 0;
  const inside = new THREE.Matrix4();
  const standing = new THREE.Matrix4();
  const corners = (roll) => {
    leaner.rotation.z = roll;
    turntable.updateMatrixWorld(true);
    inside.copy(turntable.matrixWorld).invert();
    const points = [];
    for (const part of model.framing) {
      // Batteries drop in from above and must not move the camera.
      if (part.battery || !isShown(part)) continue;
      const { node, rest, wing } = part;
      const world = rest
        ? standing.compose(node.position, rest, node.scale).premultiply(node.parent.matrixWorld)
        : node.matrixWorld;
      for (const point of part.points) {
        const placed = point.clone().applyMatrix4(world).applyMatrix4(inside);
        const both = hovering
          ? [placed.clone().setY(placed.y + BOB), placed.setY(placed.y - model.hoverDrop)]
          : [placed];
        for (const p of both) p.wing = !!wing;
        points.push(...both);
      }
    }
    return points;
  };
  const upright = corners(0);
  const leaning = lean ? corners(lean) : upright;
  leaner.rotation.z = lean;
  leaner.position.z = offset;
  leaner.position.y = height;
  turntable.updateMatrixWorld(true);

  // The view tips with the scooter onto its stand, and levels out again as the
  // user looks down from above, where tipping would only spin the picture.
  const tipped = lean * (1 - THREE.MathUtils.smoothstep(values.userPitch.value, 0, LEVEL_OUT));
  const tip = new THREE.Quaternion().setFromAxisAngle(FORWARD, tipped);

  // Aim at a fixed spot inside the upright scooter, on its centre plane, so that
  // nothing slides from side to side while it turns.
  const box = new THREE.Box3().setFromPoints(upright);
  const centre = box.getCenter(new THREE.Vector3()).setX(0);
  const aim = centre.clone().applyQuaternion(tip);
  // Sideways it only moves for the stand, and only part of the way: centring
  // the leaning scooter fully would slide its wheels far across the view.
  const shiftX = (1 - LEAN_CENTRING) * Math.sin(tipped) * centre.y;

  // The camera's axes with the turntable at `yaw`.
  const axes = (yaw) => {
    const back = new THREE.Vector3(
      -Math.cos(elevation) * Math.sin(yaw), Math.sin(elevation), Math.cos(elevation) * Math.cos(yaw),
    ).applyQuaternion(tip);
    const right = UP.clone().cross(back).normalize();
    return [right, back.clone().cross(right), back];
  };

  const fillY = state?.showcase || state?.spin ? SHOWCASE_HEIGHT : FILL_HEIGHT;

  // Head-on and from behind the picture is centred between top and bottom, and
  // so it is from the sides; in between it moves evenly from one to the other.
  // With perspective nearer parts reach further, so the middle of the picture
  // is not the middle in space: it is found from the top and bottom-most
  // points as seen from about as far off as fitting the height takes.
  const tall = new THREE.Box3().setFromPoints(leaning).getSize(new THREE.Vector3()).y;
  const far = tall / (2 * Math.tan((FOV * DEG) / 2) * fillY);
  const middle = (yaw) => {
    const [, up, back] = axes(yaw);
    const depth = (p) => Math.max(far - (p.dot(back) - aim.dot(back)), far / 2);
    let offset = 0;
    for (let pass = 0; pass < 3; pass++) {
      let low = null;
      let high = null;
      let least = Infinity;
      let most = -Infinity;
      for (const p of leaning) {
        const seen = (p.dot(up) - aim.dot(up) - offset) / depth(p);
        if (seen < least) [least, low] = [seen, p];
        if (seen > most) [most, high] = [seen, p];
      }
      const [a, b] = [high.dot(up) - aim.dot(up), low.dot(up) - aim.dot(up)];
      const [top, bottom] = [depth(high), depth(low)];
      offset = (a * bottom + b * top) / (top + bottom);
    }
    return offset;
  };
  const ends = (middle(0) + middle(Math.PI)) / 2;
  const sides = (middle(Math.PI / 2) + middle(-Math.PI / 2)) / 2;
  const turned = (yaw) => Math.sin(yaw) ** 2; // 0 head-on or behind, 1 sideways
  const seatShift = new THREE.Vector3();
  const targetAt = (yaw, [right, up]) => aim.clone()
    .addScaledVector(right, shiftX)
    .addScaledVector(up, THREE.MathUtils.lerp(ends, sides, turned(yaw)))
    .add(seatShift);

  // How far off the camera has to be for everything to fit with the turntable
  // at `yaw`.
  const need = (yaw, points = leaning) => {
    const basis = axes(yaw);
    const [right, up, back] = basis;
    const target = targetAt(yaw, basis);
    const [x, y, z] = [target.dot(right), target.dot(up), target.dot(back)];
    const fillX = THREE.MathUtils.lerp(FRONT.width, REAR_QUARTER.width, Math.max(turned(yaw), view));
    const tanY = Math.tan((FOV * DEG) / 2) * fillY;
    const tanX = Math.tan((FOV * DEG) / 2) * aspect * fillX;
    let most = 0;
    for (const p of points) {
      const across = Math.abs(p.dot(right) - x);
      const along = Math.abs(p.dot(up) - y);
      most = Math.max(most, p.dot(back) - z + Math.max(across / tanX, along / tanY));
    }
    return most;
  };

  // The open seat is one view rather than a turn, so what it shows is centred
  // exactly from side to side. The shift is worked out where the view comes to
  // rest and then stays put, so that dragging does not slide the scooter about.
  if (view > 0) {
    const basis = axes(REAR_QUARTER.yaw);
    const [right, , back] = basis;
    const target = targetAt(REAR_QUARTER.yaw, basis);
    const [x, z] = [target.dot(right), target.dot(back)];
    const distance = need(REAR_QUARTER.yaw);
    let left = Infinity;
    let rightmost = -Infinity;
    for (const p of leaning) {
      // Nearer points reach further across the picture.
      const across = (p.dot(right) - x) / (distance - (p.dot(back) - z));
      left = Math.min(left, across);
      rightmost = Math.max(rightmost, across);
    }
    seatShift.copy(right).multiplyScalar(((left + rightmost) / 2) * distance * view);
  }

  // The zoom is a sine wave over the turn, `near + swing * sin²(yaw)`: the one
  // that stays closest while still fitting the scooter at every angle.
  // The bat wings are left out of it: they reach furthest at odd angles, and
  // making room for that all the way round would shrink every view.
  const body = leaning.filter((p) => !p.wing);
  const samples = Array.from({ length: 24 }, (_, i) => {
    const yaw = (i / 24) * Math.PI * 2;
    return [turned(yaw), need(yaw, body)];
  });
  const nearFor = (swing) => samples.reduce((near, [at, far]) => Math.max(near, far - swing * at), 0);
  // The weight must differ from every sin²(yaw) sampled (0.25 is one). Where it
  // matches one, a whole range of swings costs the same and rounding picks one
  // of them anew each frame: the zoom jumps.
  const cost = (swing) => nearFor(swing) + SWING_COST * swing;
  let high = samples.reduce((most, [, far]) => Math.max(most, far), 0);
  let low = -high;
  for (let i = 0; i < 40; i++) {
    const third = (high - low) / 3;
    if (cost(low + third) < cost(high - third)) high -= third;
    else low += third;
  }
  const yaw = turntable.rotation.y;
  let reach = nearFor(low) + low * turned(yaw);
  if (body.length < leaning.length) {
    // The zoom opens for the wings only as far as the angle on screen needs,
    // taken over a little either side so that it moves softly.
    const wide = [-10, 0, 10].reduce((sum, by) => sum + need(yaw + by * DEG), 0) / 3;
    reach = (reach + wide + Math.hypot(reach - wide, 0.04)) / 2;
  }

  const basis = axes(yaw);
  const target = targetAt(yaw, basis).applyMatrix4(turntable.matrixWorld);
  const back = basis[2].applyQuaternion(turntable.quaternion);
  camera.aspect = aspect;
  camera.position.copy(target).addScaledVector(back, reach);
  camera.lookAt(target);
  camera.updateProjectionMatrix();
  camera.updateMatrixWorld();
}

function isShown(part) {
  for (let o = part.node; o && o !== model.root; o = o.parent) if (!o.visible) return false;
  return true;
}

// ---- state changes ---------------------------------------------------------

function update(next) {
  const previous = state;
  state = next;
  const solid = next.presence === 'solid';
  const still = !!next.reduceMotion;
  const ms = (value) => (still ? 0 : value);
  const move = (name, target, duration, options = {}) =>
    values[name].to(target, ms(duration), { ...options, delay: ms(options.delay || 0) });

  ghostMaterial.uniforms.color.value.set(next.ghostColor || '#8899aa');

  // An entrance replaces the ghost: the scooter is solid and rolls into view.
  if (!previous && next.arrive && solid && !still) {
    values.presence.value = values.presence.target = 1;
    values.roll.value = values.roll.target = 1;
    values.side.value = values.side.target = 1;
    values.roll.to(0, ROLL_IN_MS, { delay: 150, curve: ease.out });
    // A turntable carries on from the side view; otherwise turn to the front.
    if (!next.spin) values.side.to(0, 900, { delay: ROLL_IN_MS, curve: ease.inOut });
  } else if (!previous && next.arrived && solid) {
    // The model was late: the app is showing a still of the scooter where it
    // would have rolled to, so start exactly there and only then turn.
    values.presence.value = values.presence.target = 1;
    values.side.value = values.side.target = 1;
    values.pace.value = values.pace.target = 0;
    values.pace.to(1, ms(900), { delay: ms(REVEAL_MS + 150), curve: ease.inOut });
  } else if (previous?.spin && !next.spin) {
    // Leave the turntable the short way round.
    const angle = values.spin.value + (values.side.value * Math.PI) / 2;
    values.side.value = values.side.target = 0;
    values.spin.value = values.spin.target = Math.atan2(Math.sin(angle), Math.cos(angle));
    move('spin', 0, 900, { curve: ease.inOut });
  }
  move('presence', solid ? 1 : 0, 500);
  // What it already is when a screen first shows it, without a movement.
  const change = (duration) => (previous ? duration : 0);
  move('hover', !solid || next.upright || next.powered ? 1 : 0, change(700), { curve: ease.inOut });
  move('winter', next.winter ? 1 : 0, change(500));
  move('wings', next.wings ? 1 : 0, change(500));
  values.xmas.to(solid ? next.lights?.xmas?.v ?? 0 : 0, change(next.lights?.xmas?.ms ?? 0));

  // Coming out of the ghost, the scooter takes on the pose and lamps it already
  // has while it fades in. Only what changes after that is played as a movement.
  const appearing = solid && values.presence.value < 1;
  const act = (duration) => (appearing ? 0 : duration);

  const upright = !solid || next.upright;
  // When the stand is all the way up or down. The lamps wait for it: on the
  // scooter it is the stand that switches between parked and ready to drive.
  let standDone = 0;
  if (!solid) {
    move('stand', 1, 500, { curve: ease.inOut });
    move('lean', 0, 500, { curve: ease.inOut });
  } else if (appearing) {
    move('stand', upright ? 1 : 0, 0);
    move('lean', upright ? 0 : 1, 500, { curve: ease.inOut });
  } else if (!upright) {
    // Lower the stand, then drop onto it.
    if (values.stand.value > 0) standDone = STAND_MS;
    move('stand', 0, STAND_MS, { curve: ease.inOut });
    move('lean', 1, 550, { delay: 400, curve: ease.drop });
  } else {
    // Lift the scooter, then fold the stand away.
    const lift = values.lean.value > 0 ? 350 : 0;
    if (values.stand.value < 1) standDone = lift + STAND_MS;
    move('lean', 0, 600, { curve: ease.inOut });
    move('stand', 1, STAND_MS, { delay: lift, curve: ease.inOut });
  }
  move('steer', solid && next.handlebarLocked ? 1 : 0, appearing ? 500 : 700, { curve: ease.inOut });

  const beam = next.lights?.beam || { v: 0, ms: 0 };
  // The wheels pick up once it is ready to drive: off its stand, headlight on.
  const driving = solid && next.driving && !still;
  values.drive.to(driving ? 1 : 0, ms(driving ? 900 : 500), {
    delay: driving ? standDone + act(beam.ms) : 0, curve: ease.inOut,
  });

  const seatOpen = solid && next.seatOpen;
  move('seat', seatOpen ? 1 : 0, act(650), { curve: ease.inOut });
  move('view', seatOpen ? 1 : 0, 900, { curve: ease.inOut });

  // With the seat shut there is nothing to see, so skip the drop.
  const batteryMs = values.seat.value > 0.001 ? 650 : 0;
  move('battery1', next.battery1 ? 1 : 0, batteryMs, { curve: ease.inOut });
  move('battery2', next.battery2 ? 1 : 0, batteryMs, { curve: ease.inOut });

  for (const lamp of ['drl', 'beam', 'tail']) {
    const light = next.lights?.[lamp] || { v: 0, ms: 0 };
    // Lamps are already lit in a still that is being taken over from.
    const arrived = !previous && next.arrived;
    move(lamp, solid ? light.v : 0, arrived ? 0 : act(light.ms), { delay: lamp === 'beam' ? standDone : 0 });
  }

  move('ripple', !solid && next.pulse && !still ? 1 : 0, 600, { curve: ease.inOut });

  if (model && (!previous || paintKey(previous) !== paintKey(next))) {
    const wipe = !still && values.presence.value >= 1 && previous && previous.paint !== 'hover' && next.paint !== 'hover';
    paint(next, wipe);
  }
  requestFrame();
}

// A slanted band sweeps up the scooter: the new paint fades in below it, over
// the old one.
const wipeNormal = new THREE.Vector3(0.35, 1, 0).normalize();
const wipeUniforms = {
  wipeHeight: { value: 0 },
  wipeSoft: { value: WIPE_SOFT },
  wipeNormal: { value: wipeNormal },
};

function softEdge(shader) {
  Object.assign(shader.uniforms, wipeUniforms);
  shader.vertexShader = shader.vertexShader
    .replace('#include <common>', '#include <common>\nuniform vec3 wipeNormal;\nvarying float vWipe;')
    .replace('#include <project_vertex>', '#include <project_vertex>\nvWipe = dot( ( modelMatrix * vec4( transformed, 1.0 ) ).xyz, wipeNormal );');
  shader.fragmentShader = shader.fragmentShader
    .replace('#include <common>', '#include <common>\nuniform float wipeHeight;\nuniform float wipeSoft;\nvarying float vWipe;')
    .replace('#include <dithering_fragment>', '#include <dithering_fragment>\ngl_FragColor.a *= 1.0 - smoothstep( wipeHeight - wipeSoft, wipeHeight + wipeSoft, vWipe );');
}

// What a scene asks the scooter to be painted, as one value to compare.
function paintKey(next) {
  return next.paint === 'custom' ? `${next.paintColor} ${next.glossy ? 'glossy' : 'matte'}` : next.paint;
}

// Custom paints still on the scooter, by paintKey.
const customs = new Map();

function customPaint(white, next) {
  const key = paintKey(next);
  let material = customs.get(key);
  if (!material) {
    material = new THREE.MeshPhysicalMaterial({
      name: white.name,
      side: white.side,
      toneMapped: false,
      ...CUSTOM_FINISH[next.glossy ? 'glossy' : 'matte'],
    });
    material.color.set(next.paintColor).multiplyScalar(CUSTOM_LEVEL);
    customs.set(key, material);
  }
  return material;
}

// Any number of colours can be asked for, so those no longer showing are freed.
function dropCustoms() {
  for (const [key, material] of customs) {
    if (model.paintable.some((mesh) => mesh.material === material)) continue;
    coming.get(material)?.dispose();
    coming.delete(material);
    material.dispose();
    customs.delete(key);
  }
}

function paint(next, wipe) {
  endWipe();
  dropCustoms();
  const custom = next.paint === 'custom';
  // Apart from its body, a custom paint goes by the black or the white scooter.
  const like = custom ? (luminance(next.paintColor) < WHITE_LOGOS_BELOW ? 'black' : 'white') : next.paint;
  const index = Math.max(0, VARIANTS.indexOf(like));
  const white = VARIANTS.indexOf('white');
  for (const mesh of model.paintable) {
    const body = mesh.userData.paints[white].name === 'Body_Paint';
    const material = custom && body ? customPaint(mesh.userData.paints[white], next) : mesh.userData.paints[index];
    if (mesh.material === material) continue;
    if (!wipe) {
      mesh.material = material;
      continue;
    }
    const over = new THREE.Mesh(mesh.geometry, comingPaint(material));
    over.renderOrder = 2.5;
    mesh.add(over);
    mesh.userData.over = over;
    mesh.userData.next = material;
  }
  if (!wipe) return;
  measureWipe();
  values.wipe.value = values.wipe.target = 0;
  moveWipe(0);
  values.wipe.to(1, WIPE_MS, { curve: ease.away });
}

// Each paint as it looks while sweeping in. Kept once made: a material thrown
// away takes its shader with it, and compiling that again holds up the next
// change of colour.
const coming = new Map();

function comingPaint(material) {
  let copy = coming.get(material);
  if (!copy) {
    copy = material.clone();
    Object.assign(copy, {
      transparent: true, opacity: 1, visible: true, depthWrite: false,
      polygonOffset: true, polygonOffsetFactor: -1, polygonOffsetUnits: -1,
      onBeforeCompile: softEdge,
    });
    coming.set(material, copy);
  }
  return copy;
}

// Once the scooter is up, gets the shaders and pictures of every paint ready, a
// paint at a time, so that the first tap on a colour waits for neither.
function readyPaints(index = 0) {
  if (index >= VARIANTS.length - 1) return; // the hover model never sweeps in
  const group = new THREE.Group();
  for (const mesh of model.paintable) {
    const material = mesh.userData.paints[index];
    group.add(new THREE.Mesh(mesh.geometry, comingPaint(material)));
    for (const map of [material.map, material.emissiveMap]) if (map) renderer.initTexture(map);
  }
  renderer.compile(group, camera, scene);
  setTimeout(() => readyPaints(index + 1), 120);
}

const wipeSpan = { from: 0, to: 0.7 };

function measureWipe() {
  const vertex = new THREE.Vector3();
  let low = Infinity;
  let high = -Infinity;
  model.root.updateMatrixWorld(true);
  for (const mesh of model.paintable) {
    // The hover model's panels, shrunk to nothing on the others, do not count.
    if (mesh.matrixWorld.determinant() === 0) continue;
    const position = mesh.geometry.attributes.position;
    for (let i = 0; i < position.count; i += 4) {
      const along = vertex.fromBufferAttribute(position, i).applyMatrix4(mesh.matrixWorld).dot(wipeNormal);
      low = Math.min(low, along);
      high = Math.max(high, along);
    }
  }
  // It starts with its edge already on the lowest panel, so that the first
  // frame shows it.
  Object.assign(wipeSpan, { from: low - 0.25 * WIPE_SOFT, to: high + WIPE_SOFT });
}

function moveWipe(amount) {
  wipeUniforms.wipeHeight.value = THREE.MathUtils.lerp(wipeSpan.from, wipeSpan.to, amount);
}

function endWipe() {
  for (const mesh of model.paintable) {
    const { over, next } = mesh.userData;
    if (!over) continue;
    mesh.remove(over);
    mesh.material = next;
    mesh.userData.over = mesh.userData.next = null;
  }
  values.wipe.tween = null;
  values.wipe.value = values.wipe.target = 1;
}

// ---- dragging --------------------------------------------------------------

// The finger moves where the scooter should be; the scooter follows with some
// weight behind it, and coasts on after a flick.
const hand = { held: false, yaw: 0, pitch: 0, turning: 0, raising: 0, at: null };

// Keeps the view's height within its limits, so that dragging back responds at once.
function withinView(pitch) {
  const usual = viewElevation() - values.userPitch.value;
  return THREE.MathUtils.clamp(pitch, -usual, TOP_VIEW - usual);
}

function drag(turn, raise = 0) {
  clearTimeout(returnTimer);
  if (!hand.held) {
    Object.assign(hand, { held: true, yaw: values.userYaw.value, pitch: values.userPitch.value, at: null });
  }
  values.userYaw.tween = null;
  values.userPitch.tween = null;
  hand.turning = hand.raising = 0;
  hand.yaw += turn;
  hand.pitch = withinView(hand.pitch + raise);
  if (state?.reduceMotion) {
    values.userYaw.value = values.userYaw.target = hand.yaw;
    values.userPitch.value = values.userPitch.target = hand.pitch;
  }
  requestFrame();
}

// Moves the scooter after the hand. Says whether it is still on its way.
function follow(now) {
  if (!hand.held) return false;
  const seconds = hand.at === null ? 1 / 60 : Math.min(now - hand.at, 50) / 1000;
  hand.at = now;

  hand.yaw += hand.turning * seconds;
  const coasted = hand.pitch + hand.raising * seconds;
  hand.pitch = withinView(coasted);
  if (hand.pitch !== coasted) hand.raising = 0; // ran into the top or bottom
  const fade = Math.exp(-seconds / COAST_SECONDS);
  hand.turning *= fade;
  hand.raising *= fade;

  const catchUp = 1 - Math.exp(-seconds / WEIGHT_SECONDS);
  let left = 0;
  for (const [value, goal] of [[values.userYaw, hand.yaw], [values.userPitch, hand.pitch]]) {
    value.value += (goal - value.value) * catchUp;
    value.target = value.value;
    left = Math.max(left, Math.abs(goal - value.value));
  }
  if (left > 0.001 || Math.abs(hand.turning) > 0.02 || Math.abs(hand.raising) > 0.02) return true;
  hand.at = null;
  return false;
}

// Lets go, `turning` and `raising` being how fast the finger was still moving.
function release(delayMs, turning = 0, raising = 0) {
  clearTimeout(returnTimer);
  if (hand.held && !state?.reduceMotion) {
    hand.turning = THREE.MathUtils.clamp(turning, -MAX_FLICK, MAX_FLICK);
    hand.raising = THREE.MathUtils.clamp(raising, -MAX_FLICK, MAX_FLICK);
    requestFrame();
  }
  returnTimer = setTimeout(() => {
    hand.held = false;
    // Go back the short way round.
    const yaw = values.userYaw.value;
    const short = Math.atan2(Math.sin(yaw), Math.cos(yaw));
    values.userYaw.value = values.userYaw.target = short;
    values.userYaw.to(0, state?.reduceMotion ? 0 : 1100, { curve: ease.inOut });
    values.userPitch.to(0, state?.reduceMotion ? 0 : 1100, { curve: ease.inOut });
    requestFrame();
  }, delayMs);
}

// ---- reuse -----------------------------------------------------------------

// Forgets the scene, ready for another screen to show the same loaded model.
function reset() {
  clearTimeout(returnTimer);
  if (model) endWipe();
  state = null;
  flash = null;
  hand.held = false;
  for (const v of Object.values(values)) v.reset();
  stepped = null;
  rippled = 0;
  bobbed = 0;
  announced = false;
  canvas.style.transition = 'none';
  canvas.style.opacity = '';
  renderer.clear();
}

// Draws once while nobody is looking, so that shaders are compiled and textures
// uploaded before the model is first shown.
function warmUp() {
  renderer.setSize(390, 420);
  values.presence.value = 0.5; // shell and solid at once
  apply();
  renderer.render(scene, camera);
  values.presence.reset();
}

// ---- loading ---------------------------------------------------------------

function resize() {
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.setSize(window.innerWidth || 1, window.innerHeight || 1);
  requestFrame();
}
window.addEventListener('resize', resize);

function decode(base64) {
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

async function load(glbBase64, hdrBase64) {
  try {
    const started = performance.now();
    // Where the time goes, for the app's log: milliseconds at the end of each step.
    const steps = { page: Math.round(started) };
    const mark = (name) => { steps[name] = Math.round(performance.now() - started); };
    const hdr = await new RGBELoader().loadAsync(`data:application/octet-stream;base64,${hdrBase64}`);
    hdr.mapping = THREE.EquirectangularReflectionMapping;
    const pmrem = new THREE.PMREMGenerator(renderer);
    const environment = pmrem.fromEquirectangular(hdr).texture;
    hdr.dispose();
    pmrem.dispose();
    scene.environment = environment;
    mark('light');

    const gltf = await new GLTFLoader().parseAsync(decode(glbBase64), '');
    mark('parse');
    model = await buildModel(gltf, environment);
    mark('build');
    warmUp();
    mark('warm');
    resize();
    post('ready', { ms: Math.round(performance.now() - started), steps });
  } catch (error) {
    post('error', { message: String(error?.stack || error) });
  }
}

window.scooter = {
  load,
  set: update,
  drag,
  release,
  reset,
  reveal,
};
post('boot', {});
