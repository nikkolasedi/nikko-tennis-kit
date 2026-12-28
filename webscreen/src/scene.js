import {
  BoxGeometry, BufferGeometry, CatmullRomCurve3, CircleGeometry, Color, CylinderGeometry, DirectionalLight, Fog, Group,
  HemisphereLight, InstancedMesh, LineBasicMaterial, LineSegments, Matrix4, Mesh, MeshBasicMaterial, MeshStandardMaterial,
  PCFSoftShadowMap, PerspectiveCamera, Quaternion, Scene, SphereGeometry, TubeGeometry, Vector3, WebGLRenderer,
} from 'three';
import { ballPosition } from './receiver.js';

const HALF_LENGTH = 11.885, SINGLES = 4.115, DOUBLES = 5.485, SERVICE = 6.4, NET_WIDTH = 6.4;
const netHeight = (x) => 0.914 + (1.07 - 0.914) * Math.min(Math.abs(x) / NET_WIDTH, 1);
const BALL_SCALE = 2.2; // A real ball would be only a few pixels wide.

export class CourtScene {
  view = 'player';
  #scene = new Scene();
  #camera = new PerspectiveCamera(50, 1, 0.1, 120);
  #eye = new Vector3(0, 2.6, 16.2);
  #target = new Vector3(0, 0.6, 2);
  #orbit = { yaw: 0, pitch: 0 };
  #racket = null; #geometryKey = '';
  #headDistance = 0.415;

  constructor(canvas) {
    this.renderer = new WebGLRenderer({ canvas, antialias: true });
    this.renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = PCFSoftShadowMap;
    this.#scene.background = new Color(0x0b0d12);
    this.#scene.fog = new Fog(0x0b0d12, 34, 75);
    this.#scene.add(new HemisphereLight(0xdfe8ff, 0x1a2420, 1.6));
    const sun = new DirectionalLight(0xffffff, 2.2);
    sun.position.set(7, 16, 9);
    sun.castShadow = true;
    sun.shadow.mapSize.set(2048, 2048);
    Object.assign(sun.shadow.camera, { left: -15, right: 15, top: 17, bottom: -17, near: 1, far: 45 });
    this.#scene.add(sun);
    this.#addCourt();

    const ballMaterial = new MeshStandardMaterial({ color: 0xd9f240, emissive: 0x7d8c1a, roughness: 0.8 });
    this.ball = new Mesh(new SphereGeometry(0.033 * BALL_SCALE, 20, 14), ballMaterial);
    this.ball.castShadow = true;
    this.ballTrail = this.#dots(140, 0.065, 0xd9f240);
    this.racketTrail = this.#dots(36, 0.016, 0xf2d58a);
    this.mark = new Mesh(new CircleGeometry(0.24, 32), new MeshBasicMaterial({ color: 0x4fd98c }));
    this.mark.rotation.x = -Math.PI / 2;
    this.#scene.add(this.ball, this.mark);
    this.#enableDragging(canvas);
  }

  #dots(count, radius, color) {
    const dots = new InstancedMesh(new SphereGeometry(radius, 8, 6), new MeshBasicMaterial({ color }), count);
    dots.frustumCulled = false;
    this.#scene.add(dots);
    return dots;
  }

  #box(size, position, color, shadow = true) {
    const mesh = new Mesh(new BoxGeometry(...size), new MeshStandardMaterial({ color, roughness: 0.95 }));
    mesh.position.set(...position);
    mesh.receiveShadow = shadow;
    this.#scene.add(mesh);
  }

  #addCourt() {
    this.#box([26, 0.02, 42], [0, -0.03, 0], 0x1c4a3f);
    this.#box([2 * DOUBLES, 0.02, 2 * HALF_LENGTH], [0, -0.01, 0], 0x275a94);
    this.#box([26, 3, 0.1], [0, 1.5, -21], 0x1a2130);
    for (const s of [-1, 1]) this.#box([0.1, 1.2, 42], [s * 13, 0.6, 0], 0x1a2130);
    const line = (w, d, x, z) => this.#box([w, 0.012, d], [x, 0.004, z], 0xf2f2f2);
    for (const s of [-1, 1]) {
      line(0.06, 2 * HALF_LENGTH, s * DOUBLES, 0);
      line(0.06, 2 * HALF_LENGTH, s * SINGLES, 0);
      line(2 * DOUBLES, 0.1, 0, s * HALF_LENGTH);
      line(2 * SINGLES, 0.06, 0, s * SERVICE);
      line(0.06, 0.3, 0, s * (HALF_LENGTH - 0.15));
    }
    line(0.06, 2 * SERVICE, 0, 0);

    const cords = [];
    for (let x = -NET_WIDTH; x <= NET_WIDTH + 1e-6; x += 0.12) cords.push(new Vector3(x, 0, 0), new Vector3(x, netHeight(x), 0));
    for (let k = 1; k < 10; k++) {
      for (const s of [-1, 1]) {
        cords.push(new Vector3(0, netHeight(0) * k / 10, 0), new Vector3(s * NET_WIDTH, netHeight(NET_WIDTH) * k / 10, 0));
      }
    }
    this.#scene.add(new LineSegments(new BufferGeometry().setFromPoints(cords),
      new LineBasicMaterial({ color: 0xaab3c2, transparent: true, opacity: 0.55 })));
    for (const s of [-1, 1]) {
      const tape = new Mesh(new CylinderGeometry(0.03, 0.03, Math.hypot(NET_WIDTH, 0.156), 8), new MeshStandardMaterial({ color: 0xffffff }));
      tape.position.set(s * NET_WIDTH / 2, (netHeight(0) + netHeight(NET_WIDTH)) / 2, 0);
      tape.rotation.z = Math.PI / 2 + s * Math.atan2(0.156, NET_WIDTH);
      tape.castShadow = true;
      const post = new Mesh(new CylinderGeometry(0.05, 0.05, 1.1, 12), new MeshStandardMaterial({ color: 0xd7b45a }));
      post.position.set(s * NET_WIDTH, 0.55, 0);
      this.#scene.add(tape, post);
    }
  }

  setGeometry(g) {
    const key = JSON.stringify(g);
    if (key === this.#geometryKey) return;
    this.#geometryKey = key;
    if (this.#racket) this.#scene.remove(this.#racket);
    const root = new Group();
    const gold = new MeshStandardMaterial({ color: 0xd7b45a, roughness: 0.35, metalness: 0.25 });
    const dark = new MeshStandardMaterial({ color: 0x2b2b2e, roughness: 0.85 });
    const center = g.length - g.headLength / 2 - g.handOffset;
    this.#headDistance = center;
    const a = g.headWidth / 2, b = g.headLength / 2;
    const rim = (t) => new Vector3(a * Math.cos(t), center + b * Math.sin(t), 0);
    const add = (geometry, material) => { const m = new Mesh(geometry, material); m.castShadow = true; root.add(m); return m; };
    const grip = add(new CylinderGeometry(0.017, 0.018, g.handOffset + 0.09, 10), dark);
    grip.position.y = (0.09 - g.handOffset) / 2;
    const ring = Array.from({ length: 48 }, (_, i) => rim(i / 48 * 2 * Math.PI));
    add(new TubeGeometry(new CatmullRomCurve3(ring, true), 96, 0.011, 10, true), gold);
    for (const degrees of [-125, -55]) {
      add(new TubeGeometry(new CatmullRomCurve3([new Vector3(0, 0.09, 0), rim(degrees * Math.PI / 180)]), 4, 0.01, 8), gold);
    }
    const strings = [];
    for (let i = -7; i <= 7; i++) {
      const x = i / 8 * a, y = b * Math.sqrt(1 - (x / a) ** 2);
      strings.push(new Vector3(x, center - y, 0), new Vector3(x, center + y, 0));
    }
    for (let i = -9; i <= 9; i++) {
      const y = i / 10 * b, x = a * Math.sqrt(1 - (y / b) ** 2);
      strings.push(new Vector3(-x, center + y, 0), new Vector3(x, center + y, 0));
    }
    root.add(new LineSegments(new BufferGeometry().setFromPoints(strings), new LineBasicMaterial({ color: 0xe8e8e8 })));
    this.#racket = root;
    this.#scene.add(root);
  }

  #enableDragging(canvas) {
    let last = null;
    canvas.addEventListener('pointerdown', (e) => { last = e; canvas.setPointerCapture(e.pointerId); });
    canvas.addEventListener('pointermove', (e) => {
      if (!last) return;
      this.#orbit.yaw -= (e.clientX - last.clientX) * 0.005;
      this.#orbit.pitch = Math.min(Math.max(this.#orbit.pitch + (e.clientY - last.clientY) * 0.004, -0.8), 0.8);
      last = e;
    });
    for (const type of ['pointerup', 'pointercancel']) canvas.addEventListener(type, () => { last = null; });
  }

  setView(view) { this.view = view; this.#orbit = { yaw: 0, pitch: 0 }; }

  resize(width, height) {
    this.renderer.setSize(width, height, false);
    this.#camera.aspect = width / height;
    // Keep the court's width in view on tall, narrow screens.
    this.#camera.fov = width >= height ? 42 : 58;
    this.#camera.updateProjectionMatrix();
  }

  #head(state) {
    return new Vector3(0, this.#headDistance, 0).applyQuaternion(new Quaternion(...state.orientation)).add(new Vector3(...state.hand));
  }

  #place(dots, points) {
    const matrix = new Matrix4();
    dots.visible = points.length > 1;
    if (!dots.visible) return;
    for (let i = 0; i < dots.count; i++) {
      const p = points[Math.floor(points.length * i / dots.count)];
      const s = 0.3 + 0.7 * i / dots.count;
      dots.setMatrixAt(i, matrix.makeScale(s, s, s).setPosition(p));
    }
    dots.instanceMatrix.needsUpdate = true;
  }

  draw(receiver, time, elapsed) {
    const around = receiver.around(time);
    if (this.#racket) {
      this.#racket.visible = around !== null;
      if (around) {
        this.#racket.quaternion.slerpQuaternions(new Quaternion(...around.before.orientation), new Quaternion(...around.after.orientation), around.share);
        this.#racket.position.lerpVectors(new Vector3(...around.before.hand), new Vector3(...around.after.hand), around.share);
      }
    }
    this.#place(this.racketTrail, receiver.trail(time).map((s) => this.#head(s)));

    const shot = receiver.visibleShot;
    const position = shot && ballPosition(shot, time);
    this.ball.visible = Boolean(position);
    if (position) this.ball.position.set(...position);
    const flown = [];
    if (position) {
      const end = Math.min(time, shot.hitTime + (shot.points.length - 1) * shot.step);
      for (let i = 0; i < 140; i++) flown.push(new Vector3(...ballPosition(shot, shot.hitTime + (end - shot.hitTime) * i / 139)));
    }
    this.#place(this.ballTrail, flown);
    this.mark.visible = Boolean(shot?.landing && time >= shot.hitTime + shot.bounceTime);
    if (this.mark.visible) {
      this.mark.position.set(shot.landing[0], 0.02, shot.landing[2]);
      this.mark.material.color.set(shot.outcome === 'good' ? 0x4fd98c : 0xe35d6a);
    }
    this.#moveCamera(position, elapsed);
    this.renderer.render(this.#scene, this.#camera);
  }

  #moveCamera(ball, elapsed) {
    let eye = [0, 2.6, 16.2], target = [0, 0.6, 2];
    if (this.view === 'side') { eye = [27, 12, 0]; target = [0, 0, 0]; }
    else if (this.view === 'top') { eye = [0, 34, 1]; target = [0, 0, 0]; }
    else if (this.view === 'ball' && ball) { eye = [ball[0] * 0.7, Math.max(ball[1], 0.5) + 1.6, ball[2] + 5.5]; target = ball; }
    // Rise after the hit: from low down the far half is only a thin strip.
    // Look up and step back for balls that fly high.
    else if (ball) {
      const high = Math.max(ball[1] - 4, 0) * 0.7;
      eye = [0, 9, 21 + high];
      target = [0, high, 3];
    }
    const wantedTarget = new Vector3(...target);
    const offset = new Vector3(...eye).sub(wantedTarget);
    const up = new Vector3(0, 1, 0);
    const sideways = new Vector3().crossVectors(up, offset).normalize();
    offset.applyAxisAngle(sideways, -this.#orbit.pitch).applyAxisAngle(up, this.#orbit.yaw);
    offset.y = Math.max(offset.y, 0.2 - wantedTarget.y);
    const share = 1 - Math.exp(-elapsed * 5);
    this.#eye.lerp(offset.add(wantedTarget), share);
    this.#target.lerp(wantedTarget, share);
    this.#camera.position.copy(this.#eye);
    this.#camera.lookAt(this.#target);
  }
}
