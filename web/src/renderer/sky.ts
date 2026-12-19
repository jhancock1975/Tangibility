import { BackSide, Color, Mesh, MeshBasicNodeMaterial, SphereGeometry, Vector3 } from 'three/webgpu';
import { clamp, dot, float, mix, normalize, positionLocal, pow, smoothstep, uniform, vec3 } from 'three/tsl';

/** Procedural Atlantis-style sky: warm horizon haze, pale teal-blue zenith, low golden sun. */
export class Sky {
  readonly mesh: Mesh;
  private readonly sun = uniform(new Vector3(-0.4, 0.35, -0.85).normalize());
  private readonly haze = uniform(new Color(1.0, 0.82, 0.62));

  constructor() {
    const dir = normalize(positionLocal);
    const up = clamp(dir.y, 0, 1);
    const zenith = vec3(0.16, 0.34, 0.62);
    const mid = vec3(0.45, 0.62, 0.78);
    const hz = vec3(this.haze as any);
    const sunDot = clamp(dot(dir, this.sun), 0, 1);
    // gradient: haze at the horizon, climbing through pale blue to deeper zenith
    let col = mix(hz, mid, smoothstep(0.0, 0.22, up));
    col = mix(col, zenith, smoothstep(0.15, 0.85, up));
    // below the horizon: fades into haze so the far ground merges with the sky
    col = mix(col, hz.mul(0.85), float(1).sub(smoothstep(-0.25, 0.0, dir.y)).mul(0.9));
    // warm glow around the sun and the disc itself (HDR, so the bloom picks it up)
    col = col.add(vec3(1.0, 0.62, 0.30).mul(pow(sunDot, float(6)).mul(0.35)));
    col = col.add(vec3(1.0, 0.78, 0.5).mul(pow(sunDot, float(48)).mul(0.9)));
    col = col.add(vec3(1.0, 0.85, 0.6).mul(smoothstep(0.9993, 0.9998, sunDot).mul(14)));

    const mat = new MeshBasicNodeMaterial();
    mat.colorNode = col;
    mat.side = BackSide;
    mat.depthWrite = false;
    mat.fog = false;
    mat.toneMapped = true;
    this.mesh = new Mesh(new SphereGeometry(900, 48, 24), mat);
    this.mesh.frustumCulled = false;
    this.mesh.renderOrder = -1000;
  }

  set(sunDirection: Vector3, haze: Color) {
    (this.sun.value as Vector3).copy(sunDirection).normalize();
    (this.haze.value as Color).copy(haze);
  }
}
