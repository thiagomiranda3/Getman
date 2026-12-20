// Inverse radial mapping bends a procedural star field around the horizon.
// Coordinates are in the same 600-unit space as the canvas disk.
#include <flutter/runtime_effect.glsl>
uniform vec2 origin;
uniform vec2 pointer;
uniform float phase;
uniform float night;
out vec4 fragColor;

float hash(vec2 cell) {
  vec3 p = fract(cell.xyx * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yzx + 33.33);
  return fract((p.x + p.y) * p.z);
}

void main() {
  vec2 p = FlutterFragCoord().xy - origin;
  float r = max(length(p), 1.0);
  float strength = 1.0 + 0.65 * exp(-length(pointer-origin)/150.0);
  vec2 uv = p * (1.0 - strength * 12000.0 / (r*r));
  vec2 grid = uv / 23.0;
  vec2 cell = floor(grid);
  float seed = hash(cell);
  vec2 pos = 0.1 + 0.8 * vec2(seed, hash(cell+71.0));
  float star = 1.0 - smoothstep(0.0, 0.045 + seed*0.054, length(fract(grid)-pos));
  float light = star * (0.74+0.26*sin(phase + 42.0*seed));
  vec3 sky = mix(vec3(0.66,0.80,0.96),vec3(0.01,0.028,0.095),night);
  vec3 rim = mix(vec3(0.89,0.59,0.31),vec3(0.98,0.40,0.09),night);
  sky = mix(sky, rim, 0.68*exp(-abs(r-98.0)/43.0));
  fragColor = vec4(mix(sky,vec3(night),light),1.0);
}
