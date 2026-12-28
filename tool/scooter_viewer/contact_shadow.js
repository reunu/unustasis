// The floor shadow, baked from the scooter itself.
//
// The scooter is looked at from underneath the floor. Whatever is closest to the
// ground casts a tight, dark patch (tyres, the foot of the kickstand) and the
// bodywork above casts a wide, faint one. The result lies on the turntable, so
// it turns and rolls along for free and only needs baking when the pose changes.
import * as THREE from 'three';

const WIDTH = 1.0; // across, with room for the lean and the blur
const LENGTH = 1.4; // along
const CENTRE_Z = -0.02;
const SIZE = 256;
// Blur steps in texels for the wide and the tight patch. Shrinking steps avoid
// the stripes a single wide blur would leave.
const BLURS = [[5, 1.4], [2.5, 0.7], [1.25, 0]];

const silhouette = `
  uniform float ground;
  varying float vHeight;
  void main() {
    vec4 world = modelMatrix * vec4( position, 1.0 );
    vHeight = world.y - ground;
    gl_Position = projectionMatrix * viewMatrix * world;
  }`;

const heights = `
  varying float vHeight;
  void main() {
    float body = pow( 1.0 - clamp( vHeight / 0.55, 0.0, 1.0 ), 1.6 );
    float touch = 1.0 - smoothstep( 0.004, 0.05, vHeight );
    gl_FragColor = vec4( body, touch, 0.0, 1.0 );
  }`;

const quad = `
  varying vec2 vUv;
  void main() {
    vUv = uv;
    gl_Position = vec4( position.xy * 2.0, 0.0, 1.0 );
  }`;

const blur = `
  uniform sampler2D map;
  uniform vec2 body;
  uniform vec2 touch;
  varying vec2 vUv;
  void main() {
    vec2 sum = vec2( 0.0 );
    float total = 0.0;
    for ( int i = -4; i <= 4; i ++ ) {
      float weight = exp( - float( i * i ) / 8.0 );
      sum += vec2(
        texture2D( map, vUv + float( i ) * body ).r,
        texture2D( map, vUv + float( i ) * touch ).g
      ) * weight;
      total += weight;
    }
    gl_FragColor = vec4( sum / total, 0.0, 1.0 );
  }`;

const floor = `
  varying vec2 vUv;
  void main() {
    vUv = uv;
    gl_Position = projectionMatrix * modelViewMatrix * vec4( position, 1.0 );
  }`;

const shade = `
  uniform sampler2D map;
  uniform float opacity;
  varying vec2 vUv;
  void main() {
    vec2 cover = texture2D( map, vec2( vUv.x, 1.0 - vUv.y ) ).rg;
    float body = min( cover.r * 1.05, 1.0 ) * 0.85;
    float touch = min( cover.g * 1.7, 1.0 );
    float dark = 1.0 - ( 1.0 - body ) * ( 1.0 - touch );
    gl_FragColor = vec4( 0.0, 0.0, 0.0, dark * opacity );
  }`;

export function createContactShadow(renderer, casters, ground) {
  for (const mesh of casters) mesh.layers.enable(1);

  // Looks straight up: right is +x and up is +z.
  const below = new THREE.OrthographicCamera(-WIDTH / 2, WIDTH / 2, LENGTH / 2, -LENGTH / 2, 0, 1);
  below.position.set(0, ground - 0.05, CENTRE_Z);
  below.up.set(0, 0, 1);
  below.lookAt(0, ground + 1, CENTRE_Z);
  below.layers.set(1);

  const target = () => new THREE.WebGLRenderTarget(SIZE, SIZE);
  const first = target();
  const second = target();

  const heightMaterial = new THREE.ShaderMaterial({
    side: THREE.DoubleSide,
    uniforms: { ground: { value: ground } },
    vertexShader: silhouette,
    fragmentShader: heights,
  });
  const blurMaterial = new THREE.ShaderMaterial({
    depthTest: false,
    depthWrite: false,
    uniforms: { map: { value: null }, body: { value: new THREE.Vector2() }, touch: { value: new THREE.Vector2() } },
    vertexShader: quad,
    fragmentShader: blur,
  });
  const screen = new THREE.Mesh(new THREE.PlaneGeometry(1, 1), blurMaterial);
  screen.frustumCulled = false;
  const flat = new THREE.OrthographicCamera();

  const material = new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    uniforms: { map: { value: first.texture }, opacity: { value: 0 } },
    vertexShader: floor,
    fragmentShader: shade,
  });
  const mesh = new THREE.Mesh(new THREE.PlaneGeometry(WIDTH, LENGTH), material);
  mesh.rotation.x = -Math.PI / 2;
  mesh.position.set(0, ground + 0.001, CENTRE_Z);

  const pass = (from, to, body, touch) => {
    blurMaterial.uniforms.map.value = from.texture;
    blurMaterial.uniforms.body.value.copy(body);
    blurMaterial.uniforms.touch.value.copy(touch);
    renderer.setRenderTarget(to);
    renderer.render(screen, flat);
  };

  return {
    mesh,
    // How far the scooter has rolled from where it parks.
    offset(z) {
      mesh.position.z = CENTRE_Z + z;
    },
    set opacity(value) {
      material.uniforms.opacity.value = value;
    },
    // The scooter must stand unturned and unrolled while this draws it.
    bake(scene) {
      scene.overrideMaterial = heightMaterial;
      renderer.setRenderTarget(first);
      renderer.render(scene, below);
      scene.overrideMaterial = null;

      // Texels are longer along the scooter than across it.
      const stretch = WIDTH / LENGTH;
      for (const [body, touch] of BLURS) {
        pass(first, second, new THREE.Vector2(body / SIZE, 0), new THREE.Vector2(touch / SIZE, 0));
        pass(
          second,
          first,
          new THREE.Vector2(0, (body * stretch) / SIZE),
          new THREE.Vector2(0, (touch * stretch) / SIZE),
        );
      }
      renderer.setRenderTarget(null);
    },
  };
}
