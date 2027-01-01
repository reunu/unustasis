// How the scooter's colors reach the screen. The model was tuned to Blender
// with three.js's AgX and a small fit on top, so the scene renders without any
// tone mapping of its own and its materials do this instead.
//
// Everything see-through mixes with what is behind it as it shows on screen,
// not as light, and therefore comes out of its shader encoded.

highp vec3 AgxContrast(highp vec3 x) {
  highp vec3 x2 = x * x;
  highp vec3 x4 = x2 * x2;
  return 15.5 * x4 * x2 - 40.14 * x4 * x + 31.96 * x4 - 6.868 * x2 * x +
         0.4298 * x2 + 0.1191 * x - 0.00232;
}

// From light to what the screen shows, both linear.
highp vec3 ScooterTone(highp vec3 color) {
  const highp mat3 to_rec2020 = mat3(
      0.6274, 0.0691, 0.0164,
      0.3293, 0.9195, 0.0880,
      0.0433, 0.0113, 0.8956);
  const highp mat3 from_rec2020 = mat3(
      1.6605, -0.1246, -0.0182,
      -0.5876, 1.1329, -0.1006,
      -0.0728, -0.0083, 1.1187);
  const highp mat3 inset = mat3(
      0.856627153315983, 0.137318972929847, 0.11189821299995,
      0.0951212405381588, 0.761241990602591, 0.0767994186031903,
      0.0482516061458583, 0.101439036467562, 0.811302368396859);
  const highp mat3 outset = mat3(
      1.1271005818144368, -0.1413297634984383, -0.14132976349843826,
      -0.11060664309660323, 1.157823702216272, -0.11060664309660294,
      -0.016493938717834573, -0.016493938717834257, 1.2519364065950405);
  color = inset * (to_rec2020 * (color * 1.344));
  color = (log2(max(color, 1e-10)) + 12.47393) / 16.499999;
  color = AgxContrast(clamp(color, 0.0, 1.0));
  // The fit to Blender.
  color = pow(max(color * 0.893 + 0.099, 0.0), vec3(1.523));
  color = mix(vec3(dot(color, vec3(0.2126, 0.7152, 0.0722))), color, 1.059);
  color = from_rec2020 * pow(max(outset * color, 0.0), vec3(2.2));
  return clamp(color, 0.0, 1.0);
}

// The floor shadow and the glows reach further than the scooter does. They fade
// at the rim of the view, [view] pixels large, and so never end in a hard line.
highp float ScooterRim(highp vec2 view) {
  highp vec2 at = gl_FragCoord.xy / view;
  highp vec2 rim = clamp(min(at, 1.0 - at) / 0.035, 0.0, 1.0);
  return rim.x * rim.y;
}

highp vec3 ScooterEncode(highp vec3 color) {
  color = clamp(color, 0.0, 1.0);
  return mix(color * 12.92, 1.055 * pow(color, vec3(0.41666)) - 0.055,
             step(0.0031308, color));
}
