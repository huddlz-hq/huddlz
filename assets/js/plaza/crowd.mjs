// The crowd. Everyone shares one low-poly body; the graphics chip poses each
// person from a dozen numbers, so hundreds of people cost one draw call.
import * as THREE from "../../vendor/three.mjs"

const POSE = `
attribute vec2 part;
attribute vec4 iPos, iAct, iPose, iCoat, iHair, iSkin, iLeg;
uniform vec3 uGlow[12];
varying vec3 vTint;
varying float vGlow;
vec2 spin(vec2 p, float a) { float c = cos(a), s = sin(a); return vec2(c * p.x - s * p.y, s * p.x + c * p.y); }
void pose(inout vec3 p, inout vec3 n) {
  float id = part.x, side = part.y;
  float sit = iPose.x, lie = iPose.y, up = iPose.z, nod = iPose.w;
  float swing = sin(iAct.x) * iAct.y, style = iHair.w;
  vTint = iCoat.rgb;
  if (id < 0.5) { // coat, some with a flared hem
    float low = clamp((19.0 - p.y) / 8.0, 0.0, 1.0);
    p.xz *= 1.0 + low * iCoat.w;
  } else if (id > 2.5 && id < 4.5) { // arms and hands hang from the shoulder
    float a = iAct.z * 1.55 + side * swing * 0.8, b = -side * (iAct.w * 1.75 + 0.14);
    p.xy = spin(p.xy, a); n.xy = spin(n.xy, a);
    p.yz = spin(p.yz, b); n.yz = spin(n.yz, b);
    p += vec3(0.0, 28.0, side * 8.2);
    if (id > 3.5) vTint = iSkin.rgb;
  } else if (id > 4.5 && id < 6.5) { // legs and shoes hang from the hip
    float a = -side * swing * 0.85 + sit * 1.42;
    p.y *= 1.0 - 0.15 * sit;
    p.xy = spin(p.xy, a); n.xy = spin(n.xy, a);
    p += vec3(0.0, 15.0, side * (3.6 + sit * 1.6));
    vTint = id > 5.5 ? vec3(iLeg.w) : iLeg.rgb;
  } else { // head and everything on it
    if (id < 1.5) vTint = iSkin.rgb;
    else if (id < 2.5) { vTint = iHair.rgb; vec3 c = vec3(-1.1, 39.4, 0.0); float big = style > 0.5 && style < 1.5 ? 1.3 : 1.0; p = c + (p - c) * big; if (big > 1.1) { p.x -= 3.3; p.y += 1.5; } if (style > 1.5 && style < 2.5 && p.y < 39.0) { p.y = 39.0 + (p.y - 39.0) * 2.5; p.x -= 0.8; } }
    else if (id < 7.5) vTint = vec3(0.012, 0.008, 0.006);
    else if (id < 8.5) { vTint = iHair.rgb; if (style < 3.5) p = vec3(0.0, 38.0, 0.0); }
    else if (id < 9.5) vTint = vec3(0.17, 0.012, 0.02);
    else { vTint = iHair.rgb; if (style < 2.5 || style > 3.5) p = vec3(-1.0, 38.0, 0.0); }
    vec2 neck = vec2(0.0, 33.0);
    p.xy = neck + spin(p.xy - neck, nod); n.xy = spin(n.xy, nod);
  }
  p.y += abs(cos(iAct.x)) * iAct.y * 1.3 - sit * 10.6;
  p.xy = spin(p.xy, lie * 1.5); n.xy = spin(n.xy, lie * 1.5); p.y += lie * 4.5;
  p *= iPos.w; p.y += up;
  p.xz = spin(p.xz, iPos.z) + iPos.xy; n.xz = spin(n.xz, iPos.z);
  vGlow = 0.0;
  for (int k = 0; k < 12; k++) { vec2 d = iPos.xy - uGlow[k].xy; vGlow += uGlow[k].z * exp(-dot(d, d) / 9000.0); }
}`

export const createCrowd = max => {
  const pos = [],
    nor = [],
    part = [],
    idx = []
  const add = (geo, id, side = 0) => {
    const p = geo.attributes.position,
      n = geo.attributes.normal,
      base = pos.length / 3
    for (let i = 0; i < p.count; i++) {
      pos.push(p.getX(i), p.getY(i), p.getZ(i))
      nor.push(n.getX(i), n.getY(i), n.getZ(i))
      part.push(id, side)
    }
    const ix = geo.index
    for (let i = 0; i < ix.count; i++) idx.push(ix.getX(i) + base)
  }
  const orb = (r, x, y, z, sx = 1, sy = 1, sz = 1, a = 10, b = 8) =>
    new THREE.SphereGeometry(r, a, b).scale(sx, sy, sz).translate(x, y, z)
  const body = [
    [0.01, 12],
    [6, 12.4],
    [7, 16],
    [7.3, 22],
    [8.2, 26.6],
    [6.6, 29.6],
    [2.8, 31.4],
    [0.01, 31.6],
  ].map(p => new THREE.Vector2(...p))
  add(new THREE.LatheGeometry(body, 14).scale(0.68, 1, 1.04), 0)
  add(orb(6.3, 0.4, 38.2, 0, 1, 1.06, 0.97, 14, 11), 1)
  add(new THREE.CylinderGeometry(2.3, 2.5, 5, 8, 1).translate(0, 32, 0), 1)
  add(orb(6.8, -1.2, 39.5, 0, 1, 1, 1, 14, 10), 2)
  for (const s of [-1, 1]) {
    add(new THREE.CapsuleGeometry(2.15, 9.5, 3, 7).translate(0, -5.6, 0), 3, s)
    add(orb(2.35, 0, -13.2, 0, 1, 1, 1, 7, 6), 4, s)
    add(new THREE.CapsuleGeometry(2.75, 8.5, 2, 7).translate(0, -6.2, 0), 5, s)
    add(orb(2.4, 1.3, -13.4, 0, 1.55, 0.72, 0.95, 8, 6), 6, s)
    add(orb(0.85, 6.35, 38.9, 2.15 * s, 0.6, 1.25, 1, 6, 5), 7)
  }
  add(orb(4.3, 4.6, 42.2, 0, 1, 0.34, 1.1, 10, 6), 8)
  const smile = orb(1, 6.2, 35.3, 0, 0.55, 0.42, 2.1, 9, 6),
    sp = smile.attributes.position
  for (let i = 0; i < sp.count; i++) {
    const z = sp.getZ(i)
    sp.setY(i, sp.getY(i) + z * z * 0.33)
    sp.setX(i, sp.getX(i) - z * z * 0.13)
  }
  add(smile, 9)
  add(orb(2.9, -3.4, 46.2, 0, 1, 1, 1, 8, 6), 10)

  const geo = new THREE.InstancedBufferGeometry()
  geo.setIndex(idx)
  geo.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3))
  geo.setAttribute("normal", new THREE.Float32BufferAttribute(nor, 3))
  geo.setAttribute("part", new THREE.Float32BufferAttribute(part, 2))
  const attr = {}
  for (const n of ["iPos", "iAct", "iPose", "iCoat", "iHair", "iSkin", "iLeg"]) {
    attr[n] = new THREE.InstancedBufferAttribute(new Float32Array(max * 4), 4)
    if (n < "iD" || n === "iPos" || n === "iPose") attr[n].setUsage(THREE.DynamicDrawUsage)
    geo.setAttribute(n, attr[n])
  }
  const glow = {value: Array.from({length: 12}, () => new THREE.Vector3())}
  const mat = new THREE.MeshLambertMaterial()
  mat.onBeforeCompile = sh => {
    sh.uniforms.uGlow = glow
    sh.vertexShader = sh.vertexShader
      .replace("#include <common>", "#include <common>\n" + POSE)
      .replace(
        "#include <beginnormal_vertex>",
        "vec3 posed = position; vec3 objectNormal = normal; pose(posed, objectNormal);",
      )
      .replace("#include <begin_vertex>", "vec3 transformed = posed;")
    sh.fragmentShader = sh.fragmentShader
      .replace(
        "#include <common>",
        "#include <common>\nvarying vec3 vTint;\nvarying float vGlow;",
      )
      .replace("#include <color_fragment>", "diffuseColor.rgb = vTint;")
      .replace(
        "#include <emissivemap_fragment>",
        "totalEmissiveRadiance += vTint * vec3(1.0, 0.72, 0.38) * vGlow;",
      )
  }
  const mesh = new THREE.Mesh(geo, mat)
  const depth = new THREE.MeshDepthMaterial()
  depth.onBeforeCompile = sh => {
    sh.uniforms.uGlow = glow
    sh.vertexShader = sh.vertexShader
      .replace("#include <common>", "#include <common>\n" + POSE)
      .replace(
        "#include <begin_vertex>",
        "vec3 transformed = position; vec3 unused = normal; pose(transformed, unused);",
      )
  }
  mesh.customDepthMaterial = depth
  mesh.castShadow = mesh.receiveShadow = true
  mesh.frustumCulled = false

  const c = new THREE.Color()
  const dye = (name, i, hex, w) => {
    c.set(hex)
    attr[name].array.set([c.r, c.g, c.b, w], i * 4)
    attr[name].needsUpdate = true
  }
  return {
    mesh,
    glow: glow.value,
    look(i, p) {
      dye("iCoat", i, p.coat, p.flare)
      dye("iHair", i, p.hair, p.style)
      dye("iSkin", i, p.skin, 0)
      dye("iLeg", i, p.legs, p.shoe)
    },
    coat(i, hex, flare) {
      dye("iCoat", i, hex, flare)
    },
    put(i, p) {
      const k = i * 4,
        a = attr.iPos.array,
        b = attr.iAct.array,
        d = attr.iPose.array
      a[k] = p.x
      a[k + 1] = p.z
      a[k + 2] = p.a
      a[k + 3] = p.k
      b[k] = p.step
      b[k + 1] = p.stride
      b[k + 2] = p.f
      b[k + 3] = p.s
      d[k] = p.sit
      d[k + 1] = p.lie
      d[k + 2] = p.up
      d[k + 3] = p.nod
    },
    flush(n) {
      geo.instanceCount = n
      attr.iPos.needsUpdate = attr.iAct.needsUpdate = attr.iPose.needsUpdate = true
    },
  }
}
