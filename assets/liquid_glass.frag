// The desktop and its lenses share one continuous field in window coordinates.
// Re-evaluating it at displaced coordinates also works on Skia and web,
// without a readback of the window or capturing any request data.
#include <flutter/runtime_effect.glsl>
uniform vec2 extent;
uniform vec2 origin;
uniform vec2 viewport;
uniform vec2 pointer;
uniform float radius;
uniform float night;
uniform float layer;
uniform float energy;
uniform float press;
uniform float bottomRadius;
out vec4 fragColor;

float band(float x, float width) {
  return 1.0 - smoothstep(0.0, width, abs(x));
}

vec3 desktop(vec2 p) {
  vec2 uv = p / viewport;
  float x = uv.x;
  float y = uv.y;
  vec3 paper = mix(vec3(.955,.964,.984),vec3(.075,.082,.102),night);
  vec3 blue = mix(vec3(.47,.74,1.),vec3(.056,.259,.595),night);
  vec3 lilac = mix(vec3(.76,.72,.995),vec3(.376,.218,.626),night);
  vec3 ice = mix(vec3(.64,.944,1.),vec3(.035,.455,.65),night);
  float arc = y - .07 - .66*(x-.56)*(x-.56) + .12*sin(5.0*x);
  float wave = x + .155*sin(5.6*y+1.0) - .12*y;
  vec3 field = mix(blue,lilac,smoothstep(.15,.95,x));
  field = mix(field,ice,band(arc-.09,.25)*.75);
  field = mix(field,blue,band(wave-.23,.23));
  field = mix(field,ice,band(wave+.012,.083)*.76);
  field += band(wave+.024,.011)*.095;
  // A second fold crosses the upper controls, revealing their edge lensing.
  float fold = arc - .16 + .125*sin(6.6*x+.4);
  field = mix(field,lilac,.39*band(fold-.055,.105));
  field += .14*band(fold,.009) + .085*band(fold,.045);
  field += (band(arc,.022)*.135 + band(wave-.25,.056)*.13
          + band(arc-.045,.12)*.12) * (1.0-.42*night);
  field -= band(arc+.04,.16)*.10 + band(wave-.185,.085)*.075;
  // Let the edges carry colour. Keep the workspace neutral around text.
  float weight = max(.91*(1.-smoothstep(.0,.41,x)),
                     .83*(1.-smoothstep(.0,.37,y)));
  weight = max(weight,.23*band(x+.5*y-1.32,.45));
  return mix(paper, field, .055+weight);
}

void main() {
  vec2 pos = FlutterFragCoord().xy;
  vec2 point = origin + pos;
  if (layer < .5) {
    fragColor = vec4(desktop(point),1.);
    return;
  }
  vec2 c = pos - extent*.5;
  float r = min(c.y > 0. ? bottomRadius : radius, min(extent.x,extent.y)*.5);
  vec2 q = abs(c) - (extent*.5-r);
  vec2 outside = max(q,vec2(0.));
  float d = max(0., r-length(outside)-min(max(q.x,q.y),0.));
  vec2 n = sign(c)*outside / max(.001,length(outside));
  float width = clamp(r*.75, 1., 12.);
  float curve = 1.-smoothstep(0.,width,d);
  float rim = 1.-smoothstep(.35,1.55,d);
  float inner = band(d-width*.48,width*.55);
  vec2 delta = pointer - point;
  float proximity = 1.-smoothstep(0.,176.,length(delta));
  float contact = press * (1.-smoothstep(0.,98.,length(delta)));
  float flash = proximity*energy + contact;
  vec2 light = normalize(vec2(-.62,-.79)+.42*(pointer/viewport-.5));
  float facing = dot(n,light);
  float spec = pow(abs(facing),4.) + .21*max(0.,-n.y);
  float fresnel = clamp(.20 + .85*spec + .70*flash, .0, 1.);
  // Concentrate light from the far side of the bevel into the inner lip.
  vec2 samplePoint = point - n * (curve*(26.+10.*flash) + 2.*inner);
  vec3 transmission = desktop(samplePoint);
  vec3 milk = mix(vec3(1.),vec3(.121,.127,.151),night);
  float luma = dot(transmission,vec3(.2126,.7152,.0722));
  float density = mix(.44+.36*(1.-luma),.38+.46*luma,night);
  vec3 body = mix(transmission,milk,density*(1.-.60*curve));
  body += (.038*inner+.11*curve*spec+.046*flash+.035*contact)*(1.-night*.28);
  body -= (.075+.022*night)*band(d-1.8,2.1)*(1.-fresnel*.6);
  body = mix(body,vec3(1.),rim*fresnel*(1.-.17*night));
  // Sheets have real content beneath them. Preserve the filtered backdrop
  // in their center, using only the optical rim and response to touch.
  float opacity = layer > 1.5 ? .76*rim+.21*curve+.06*flash : .92;
  opacity = clamp(opacity,0.,1.);
  fragColor = vec4(clamp(body,0.,1.)*opacity,opacity);
}
