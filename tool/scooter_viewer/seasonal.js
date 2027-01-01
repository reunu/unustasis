// Seasonal extras, made from the model itself the first time they are wanted:
// snow that settles on whatever faces the sky, icicles, a string of Christmas
// lights, and bat wings for Halloween. 1 unit is 2 m, +z is forward.
import * as THREE from 'three';

const SNOW_DEPTH = 0.014;
const CELL = 0.004;
const SMALLEST_PATCH = 0.0005; // in model units squared, about 20 square cm
const WIDTH = 0.7;
const LENGTH = 1.1;
// Parts that stay clear of snow: they turn, slide, light up or sit inside.
const SNOW_FREE = /^(Wheel_|Battery_|Seat_Bin|Kickstand|Arch_Interior|Hover_|Headlight|Indicator_|Tail_Light|Plate_Light|Side_Logos)/;

const nodeOf = (object, pattern) => {
  for (let o = object; o; o = o.parent) if (pattern.test(o.name)) return o;
  return null;
};

// The meshes' vertices and triangles as they sit on the scooter.
function measure(root, meshes) {
  root.updateMatrixWorld(true);
  const inverse = root.matrixWorld.clone().invert();
  return meshes.map((mesh) => {
    const matrix = inverse.clone().multiply(mesh.matrixWorld);
    const position = mesh.geometry.attributes.position;
    const points = Array.from({ length: position.count }, (_, i) =>
      new THREE.Vector3().fromBufferAttribute(position, i).applyMatrix4(matrix));
    const index = mesh.geometry.index?.array ?? points.map((_, i) => i);
    return { mesh, matrix, points, index };
  });
}

// The highest surface above every spot of the floor, so that nothing gets
// snowed on under a roof.
function skyline(parts) {
  const across = Math.ceil(WIDTH / CELL);
  const along = Math.ceil(LENGTH / CELL);
  const top = new Float32Array(across * along).fill(-Infinity);
  const column = (x) => THREE.MathUtils.clamp(Math.floor((x + WIDTH / 2) / CELL), 0, across - 1);
  const row = (z) => THREE.MathUtils.clamp(Math.floor((z + LENGTH / 2) / CELL), 0, along - 1);
  for (const { points, index } of parts) {
    for (let t = 0; t < index.length; t += 3) {
      const a = points[index[t]];
      const b = points[index[t + 1]];
      const c = points[index[t + 2]];
      const area = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z);
      if (Math.abs(area) < 1e-10) continue;
      for (let j = row(Math.min(a.z, b.z, c.z)); j <= row(Math.max(a.z, b.z, c.z)); j++) {
        const z = (j + 0.5) * CELL - LENGTH / 2;
        for (let i = column(Math.min(a.x, b.x, c.x)); i <= column(Math.max(a.x, b.x, c.x)); i++) {
          const x = (i + 0.5) * CELL - WIDTH / 2;
          const u = ((b.x - x) * (c.z - z) - (c.x - x) * (b.z - z)) / area;
          const v = ((c.x - x) * (a.z - z) - (a.x - x) * (c.z - z)) / area;
          const w = 1 - u - v;
          if (u < -0.02 || v < -0.02 || w < -0.02) continue;
          const y = u * a.y + v * b.y + w * c.y;
          if (y > top[i + j * across]) top[i + j * across] = y;
        }
      }
    }
  }
  return (p) => p.y >= top[column(p.x) + row(p.z) * across] - 0.018;
}

const lumps = (p) => 0.5 + 0.25 * Math.sin(p.x * 173 + p.z * 61) + 0.25 * Math.sin(p.z * 131 - p.x * 47);

// Leaves out patches too small to read as snow: they look like stickers.
function withoutSpecks(faces, places) {
  const parent = places.map((_, i) => i);
  const find = (i) => {
    while (parent[i] !== i) i = parent[i] = parent[parent[i]];
    return i;
  };
  for (let t = 0; t < faces.length; t += 3) {
    parent[find(faces[t + 1])] = find(faces[t]);
    parent[find(faces[t + 2])] = find(faces[t]);
  }
  const area = new Map();
  const edge = new THREE.Vector3();
  const other = new THREE.Vector3();
  for (let t = 0; t < faces.length; t += 3) {
    edge.subVectors(places[faces[t + 1]].point, places[faces[t]].point);
    other.subVectors(places[faces[t + 2]].point, places[faces[t]].point);
    const patch = find(faces[t]);
    area.set(patch, (area.get(patch) || 0) + edge.cross(other).length() / 2);
  }
  return faces.filter((id) => area.get(find(id)) > SMALLEST_PATCH);
}

// A blanket over the upward-facing part of one mesh, pushed straight up.
function blanket({ points, index, matrix }, exposed, material) {
  // One vertex per place, however many the mesh has there, so it cannot crack.
  const ids = new Map();
  const places = [];
  const of = points.map((p) => {
    const key = `${Math.round(p.x * 900)},${Math.round(p.y * 900)},${Math.round(p.z * 900)}`;
    if (!ids.has(key)) {
      ids.set(key, places.length);
      places.push({ point: p, normal: new THREE.Vector3(), near: new Set() });
    }
    return ids.get(key);
  });
  const edge = new THREE.Vector3();
  const other = new THREE.Vector3();
  for (let t = 0; t < index.length; t += 3) {
    const [a, b, c] = [of[index[t]], of[index[t + 1]], of[index[t + 2]]];
    edge.subVectors(places[b].point, places[a].point);
    other.subVectors(places[c].point, places[a].point);
    edge.cross(other);
    for (const [id, one, two] of [[a, b, c], [b, c, a], [c, a, b]]) {
      places[id].normal.add(edge);
      places[id].near.add(one).add(two);
    }
  }
  const settled = places.map(({ point, normal }) =>
    (exposed(point) ? THREE.MathUtils.smoothstep(normal.normalize().y, 0.5, 0.85) : 0));
  const cover = places.map(({ near }, i) => {
    let sum = 0;
    for (const n of near) sum += settled[n];
    return near.size ? (settled[i] + sum / near.size) / 2 : settled[i];
  });

  const kept = [];
  for (let t = 0; t < index.length; t += 3) {
    const face = [of[index[t]], of[index[t + 1]], of[index[t + 2]]];
    if (Math.max(...face.map((id) => cover[id])) > 0.2) kept.push(...face);
  }
  const patches = withoutSpecks(kept, places);
  if (!patches.length) return null;

  const back = matrix.clone().invert();
  const vertex = new Map();
  const position = [];
  const amount = [];
  const faces = patches.map((id) => {
    if (!vertex.has(id)) {
      const p = places[id].point.clone();
      p.y += 0.001 + SNOW_DEPTH * cover[id] * (0.55 + 0.9 * lumps(p));
      p.applyMatrix4(back);
      vertex.set(id, amount.length);
      position.push(p.x, p.y, p.z);
      amount.push(cover[id]);
    }
    return vertex.get(id);
  });
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(position, 3));
  geometry.setAttribute('cover', new THREE.Float32BufferAttribute(amount, 1));
  geometry.setIndex(faces);
  geometry.computeVertexNormals();
  return new THREE.Mesh(geometry, material);
}

function snowMaterial() {
  // A touch of its own light, bluish, so that it still reads on white paint.
  const material = new THREE.MeshStandardMaterial({ color: 0xeef6ff, emissive: 0x3d5266, roughness: 0.75 });
  material.onBeforeCompile = (shader) => {
    shader.vertexShader = shader.vertexShader
      .replace('#include <common>', '#include <common>\nattribute float cover;\nvarying float vCover;')
      .replace('#include <begin_vertex>', '#include <begin_vertex>\nvCover = cover;');
    shader.fragmentShader = shader.fragmentShader
      .replace('#include <common>', '#include <common>\nvarying float vCover;')
      .replace('#include <clipping_planes_fragment>', '#include <clipping_planes_fragment>\nif ( vCover < 0.22 ) discard;');
  };
  return material;
}

// The lowest vertex within `reach` of a spot, seen from above.
function lowestNear(parts, x, z, reach) {
  let low = null;
  for (const { points } of parts) {
    for (const p of points) {
      if (Math.abs(p.x - x) > reach || (z !== null && Math.abs(p.z - z) > reach)) continue;
      if (!low || p.y < low.y) low = p;
    }
  }
  return low;
}

function icicles(parts, group, onBars, material) {
  const paint = parts.filter((p) => nodeOf(p.mesh, /^Body$/) && /^Body_Paint/.test(p.mesh.material.name));
  const bars = parts.filter((p) => nodeOf(p.mesh, /^Handlebar$/));
  const hang = (to, at, length) => {
    if (!at) return;
    const cone = new THREE.ConeGeometry(0.0042, length, 6);
    cone.rotateX(Math.PI);
    cone.translate(0, -length / 2, 0);
    const mesh = new THREE.Mesh(cone, material);
    mesh.position.copy(at);
    to.add(mesh);
  };
  for (const side of [-1, 1]) {
    [[0.164, 0.024], [0.18, 0.038], [0.205, 0.022]].forEach(([x, length]) => hang(onBars, lowestNear(bars, side * x, null, 0.005), length));
    [[-0.31, 0.022], [-0.28, 0.04], [-0.25, 0.028], [-0.22, 0.018]].forEach(
      ([z, length]) => hang(group, lowestNear(paint, side * 0.115, z, 0.016), length),
    );
  }
}

function halo() {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 64;
  const context = canvas.getContext('2d');
  const fade = context.createRadialGradient(32, 32, 2, 32, 32, 32);
  fade.addColorStop(0, 'rgba(255,255,255,1)');
  fade.addColorStop(0.25, 'rgba(255,255,255,0.65)');
  fade.addColorStop(1, 'rgba(255,255,255,0)');
  context.fillStyle = fade;
  context.fillRect(0, 0, 64, 64);
  return new THREE.CanvasTexture(canvas);
}

// A string of red and green lights: wound round the grips and draped across the
// front of the shield above the headlight. `steer` lets the drape follow the
// grips it hangs from, given how the handlebar has moved.
function christmasLights(parts, group, onBars) {
  const bars = parts.filter((p) => nodeOf(p.mesh, /^Handlebar$/));
  const shield = parts.filter((p) => nodeOf(p.mesh, /^Body$/));
  // The grips end at 0.188 out from the middle; the mirrors sit above them.
  const gripCentre = (side) => {
    const sum = new THREE.Vector3();
    let count = 0;
    for (const { points } of bars) {
      for (const p of points) {
        if (Math.abs(p.x - side * 0.16) > 0.006 || p.y > 0.6) continue;
        sum.add(p);
        count++;
      }
    }
    return count ? sum.divideScalar(count) : new THREE.Vector3(side * 0.16, 0.553, 0.152);
  };
  // A point just in front of the bodywork.
  const onShield = (x, y) => {
    let z = -Infinity;
    for (const { points } of shield) {
      for (const p of points) {
        if (Math.abs(p.x - x) < 0.014 && Math.abs(p.y - y) < 0.014) z = Math.max(z, p.z);
      }
    }
    return new THREE.Vector3(x, y, Number.isFinite(z) ? z + 0.012 : 0.33);
  };

  const [right, left] = [gripCentre(-1), gripCentre(1)];
  const wrap = (side, centre) => Array.from({ length: 49 }, (_, i) => {
    const s = i / 48;
    const turn = s * Math.PI * 6;
    return new THREE.Vector3(side * (0.133 + 0.052 * s), centre.y + 0.015 * Math.cos(turn), centre.z + 0.015 * Math.sin(turn));
  });
  const front = [onShield(0.078, 0.5), onShield(0, 0.462), onShield(-0.078, 0.5)];
  // From the grip to the shield, half of the way along it only half follows.
  const swag = (side, centre, moved) => {
    const grip = new THREE.Vector3(side * 0.133, centre.y - 0.015, centre.z);
    const slack = new THREE.Vector3(side * 0.112, centre.y - 0.05, centre.z + 0.075);
    if (!moved) return [grip, slack];
    return [grip.applyMatrix4(moved), slack.lerp(slack.clone().applyMatrix4(moved), 0.5)];
  };
  const draped = (moved) => new THREE.CatmullRomCurve3(
    [...swag(1, left, moved), ...front, ...swag(-1, right, moved).reverse()],
  );
  const tube = (curve) => new THREE.TubeGeometry(curve, 96, 0.0019, 5);

  const cable = new THREE.MeshStandardMaterial({ color: 0x24402a, roughness: 0.6 });
  const drape = draped();
  const string = new THREE.Mesh(tube(drape), cable);
  group.add(string);
  const wraps = [wrap(1, left), wrap(-1, right)].map((points) => new THREE.CatmullRomCurve3(points));
  for (const curve of wraps) onBars.add(new THREE.Mesh(tube(curve), cable));

  const texture = halo();
  const colours = [[0xff2b20, 0x7a1d18], [0x25d63a, 0x1b5a26]].map(([lit, dark]) => ({
    bulb: new THREE.MeshStandardMaterial({ color: dark, emissive: lit, emissiveIntensity: 0, roughness: 0.3 }),
    glow: new THREE.SpriteMaterial({ map: texture, color: lit, transparent: true, depthWrite: false, opacity: 0, toneMapped: false }),
    lit: new THREE.Color(lit),
    dark: new THREE.Color(dark),
  }));
  const bulb = new THREE.SphereGeometry(0.0062, 8, 6);
  let n = 0;
  const placeOn = (curve, lights) => lights.forEach((light, i) => {
    const at = curve.getPointAt((i + 0.5) / lights.length);
    at.y -= 0.008;
    for (const object of light) object.position.copy(at);
  });
  const hang = (to, curve, count) => {
    const lights = Array.from({ length: count }, () => {
      const colour = colours[n++ % 2];
      const mesh = new THREE.Mesh(bulb, colour.bulb);
      mesh.scale.y = 1.5;
      const glow = new THREE.Sprite(colour.glow);
      glow.scale.setScalar(0.038);
      glow.renderOrder = 6;
      to.add(mesh, glow);
      return [mesh, glow];
    });
    placeOn(curve, lights);
    return lights;
  };
  const hung = hang(group, drape, 15);
  for (const curve of wraps) hang(onBars, curve, 4);
  return {
    colours,
    steer(moved) {
      const curve = draped(moved);
      string.geometry.dispose();
      string.geometry = tube(curve);
      placeOn(curve, hung);
    },
  };
}

function fade(materials, opacity) {
  for (const material of materials) {
    const transparent = opacity < 1 || material.userData.seeThrough === true;
    if (material.transparent !== transparent) {
      material.transparent = transparent;
      material.needsUpdate = true;
    }
    material.opacity = opacity * (material.userData.seeThrough ? 0.88 : 1);
  }
}

// `meshes` are the scooter's solid meshes, `root` the model they belong to and
// `steering` the node that turns with the handlebar. Made in steps, so that it
// need not hold up anything on screen: every call to `next()` has to find the
// scooter at rest.
export function* buildWinter(root, meshes, steering) {
  const parts = measure(root, meshes);
  yield;
  // A battery that is not in waits above the seat and would keep the snow off it.
  const exposed = skyline(parts.filter((part) => !nodeOf(part.mesh, /^Battery_/)));
  yield;
  const snow = snowMaterial();
  const covers = [];
  for (const part of parts) {
    if (nodeOf(part.mesh, SNOW_FREE)) continue;
    const cover = blanket(part, exposed, snow);
    if (!cover) continue;
    cover.renderOrder = 2;
    cover.visible = false;
    part.mesh.add(cover);
    covers.push(cover);
    yield;
  }

  const group = new THREE.Group();
  const ice = new THREE.MeshStandardMaterial({ color: 0xbfe9fa, roughness: 0.12, transparent: true });
  ice.userData.seeThrough = true;
  const onBars = new THREE.Group();
  icicles(parts, group, onBars, ice);
  const { colours, steer } = christmasLights(parts, group, onBars);
  group.visible = onBars.visible = false;
  root.add(group, onBars);
  steering.attach(onBars);

  // How the handlebar has moved from where it was at rest, as `root` sees it.
  const place = () => root.matrixWorld.clone().invert().multiply(steering.matrixWorld);
  const unmoved = place().invert();
  const turned = steering.quaternion.clone();

  const solid = [snow, ice, ...[...group.children, ...onBars.children]
    .map((c) => c.material).filter((m) => !m.isSpriteMaterial && m !== ice)];
  return {
    // `presence` is how solid the scooter is, `lit` how brightly the bulbs glow.
    update(amount, presence, lit) {
      const opacity = amount * presence;
      group.visible = onBars.visible = opacity > 0.001;
      if (group.visible && !turned.equals(steering.quaternion)) {
        turned.copy(steering.quaternion);
        steering.updateWorldMatrix(true, false);
        steer(place().multiply(unmoved));
      }
      for (const cover of covers) cover.visible = group.visible;
      fade(solid, opacity);
      for (const colour of colours) {
        colour.bulb.emissiveIntensity = 1.7 * lit;
        colour.bulb.color.copy(colour.dark).lerp(colour.lit, lit);
        colour.glow.opacity = 0.7 * lit * opacity;
      }
    },
  };
}

// ---- bat wings -------------------------------------------------------------

// Traced from images/decoration/wings.webp, its right wing, in its pixels.
const SPAN = 0.4 / 824;
const at = (x, y) => new THREE.Vector2((x - 1052) * SPAN, (310 - y) * SPAN);

function wingShape() {
  const shape = new THREE.Shape();
  const to = (x, y) => shape.lineTo(...at(x, y).toArray());
  const curve = (cx, cy, x, y) => shape.quadraticCurveTo(...at(cx, cy).toArray(), ...at(x, y).toArray());
  shape.moveTo(...at(1067, 118).toArray());
  curve(1240, 85, 1397, 14);
  to(1683, 8);
  curve(1775, 55, 1860, 162);
  curve(1760, 148, 1672, 158);
  curve(1662, 195, 1684, 258);
  curve(1555, 185, 1440, 341);
  curve(1340, 285, 1240, 341);
  curve(1180, 385, 1150, 372);
  curve(1100, 405, 1052, 420);
  return shape;
}

const BONES = [
  [[1072, 112], [1183, 157], [1397, 18], [1683, 14]],
  [[1397, 18], [1860, 162]],
  [[1397, 18], [1600, 150], [1684, 256]],
  [[1397, 18], [1418, 200], [1440, 338]],
];

export function createWings(root) {
  const shape = wingShape();
  const membrane = new THREE.ShapeGeometry(shape, 10);
  const top = new THREE.Color(0x1c1a1b);
  const bottom = new THREE.Color(0x56271d);
  const position = membrane.attributes.position;
  const colours = [];
  for (let i = 0; i < position.count; i++) {
    const t = THREE.MathUtils.clamp(0.5 - position.getY(i) / (480 * SPAN), 0, 1);
    colours.push(...top.clone().lerp(bottom, t).toArray());
  }
  membrane.setAttribute('color', new THREE.Float32BufferAttribute(colours, 3));
  const skin = new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.8, side: THREE.DoubleSide });
  const bone = new THREE.MeshStandardMaterial({ color: 0x0b0a0a, roughness: 0.55 });
  const bones = BONES.map((line, i) => {
    const points = line.map(([x, y]) => new THREE.Vector3(...at(x, y).toArray(), 0));
    const curve = points.length === 2 ? new THREE.LineCurve3(...points) : new THREE.CatmullRomCurve3(points, false, 'catmullrom', 0.1);
    return new THREE.TubeGeometry(curve, 24, i ? 0.0028 : 0.0055, 6);
  });

  const outline = shape.getPoints(10).map((p) => new THREE.Vector3(p.x, p.y, 0));
  const wings = [-1, 1].map((side) => {
    const wing = new THREE.Group();
    // Swept back, so that they show from the side too, and raised a little.
    wing.rotation.set(0, side * THREE.MathUtils.degToRad(30), side * THREE.MathUtils.degToRad(10), 'YZX');
    wing.position.set(side * 0.108, 0.36, -0.09);
    const sheet = new THREE.Mesh(membrane, skin);
    const meshes = [sheet, ...bones.map((geometry) => new THREE.Mesh(geometry, bone))];
    for (const mesh of meshes) mesh.scale.x = side;
    wing.add(...meshes);
    root.add(wing);
    return { wing, sheet };
  });

  return {
    // For fitting the camera around them.
    framing: wings.map(({ sheet }) => ({ node: sheet, battery: false, wing: true, points: outline })),
    // `open` from 0, folded away, to 1. They unfold by growing out of the
    // sides, so that the camera makes room for them as smoothly as they appear.
    update(open) {
      for (const { wing } of wings) {
        wing.visible = open > 0.001;
        wing.scale.setScalar(Math.max(open, 0.001));
      }
      fade([skin, bone], Math.min(1, open * 2.5));
    },
  };
}
