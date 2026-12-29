import {
  BoxGeometry, BufferGeometry, CatmullRomCurve3, CircleGeometry, Color, CylinderGeometry, DirectionalLight, Fog, Group,
  HemisphereLight, InstancedMesh, LineBasicMaterial, LineSegments, Matrix4, Mesh, MeshBasicMaterial, MeshStandardMaterial,
  PCFSoftShadowMap, PerspectiveCamera, Quaternion, Scene, SphereGeometry, TubeGeometry, Vector3, WebGLRenderer,
} from 'three';
import { ballPosition, tossPosition } from './receiver.js';

const HALF_LENGTH = 11.885, SINGLES = 4.115, DOUBLES = 5.485, SERVICE = 6.4, NET_WIDTH = 6.4;
const netHeight = (x) => 0.914 + (1.07 - 0.914) * Math.min(Math.abs(x) / NET_WIDTH, 1);
// Same as BodyFigure.radii in the app.
const BODY_RADII = [0.11, 0.065, 0.08, 0.042, 0.034, 0.042, 0.034, 0.065, 0.045, 0.065, 0.045];
const BALL_SCALE = 2.2; // A real ball would be only a few pixels wide.

export class CourtScene {
  view = 'player';
  #scene = new Scene();
  #camera = new PerspectiveCamera(50, 1, 0.1, 120);
  #eye = new Vector3(0, 2.6, 16.2);
  #target3 = new Vector3(0, 0.6, 2);
  #orbit = { yaw: 0, pitch: 0 };
  #racket = null; #second = null; #figure = null; #player = null; #target = null; #targetKey = ''; #geometryKey = '';
  /** Camera of the second player when the screen is divided. */
  #secondCamera = new PerspectiveCamera(50, 1, 0.1, 120);
  #size = [1, 1];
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
    for (const old of [this.#racket, this.#second, this.#figure?.root, this.#player?.root]) if (old) this.#scene.remove(old);
    this.#headDistance = g.length - g.headLength / 2 - g.handOffset;
    this.#racket = this.#makeRacket(g);
    this.#second = this.#makeRacket(g);
    this.#figure = this.#makeFigure(g);
    this.#player = this.#makeFigure(g);
    this.#scene.add(this.#racket, this.#second, this.#figure.root, this.#player.root);
  }

  /** The animated player with a see-through racket. */
  #makeFigure(g) {
    const root = new Group();
    const skin = new MeshStandardMaterial({ color: 0x9fb0d0, roughness: 0.7 });
    const head = new Mesh(new SphereGeometry(0.11, 24, 16), skin);
    const rod = new CylinderGeometry(1, 1, 1, 16).translate(0, 0.5, 0);
    const bones = Array.from({ length: 11 }, () => new Mesh(rod, skin));
    for (const part of [head, ...bones]) part.castShadow = true;
    const racket = this.#makeRacket(g, new MeshBasicMaterial({ color: 0x40c8d8, transparent: true, opacity: 0.6 }));
    root.add(head, racket, ...bones);
    root.visible = false;
    return { root, head, bones, racket };
  }

  #makeRacket(g, tint = null) {
    const root = new Group();
    const gold = tint ?? new MeshStandardMaterial({ color: 0xd7b45a, roughness: 0.35, metalness: 0.25 });
    const dark = tint ?? new MeshStandardMaterial({ color: 0x2b2b2e, roughness: 0.85 });
    const center = g.length - g.headLength / 2 - g.handOffset;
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
    root.add(new LineSegments(new BufferGeometry().setFromPoints(strings), new LineBasicMaterial({ color: tint ? 0x40c8d8 : 0xe8e8e8 })));
    root.visible = false;
    return root;
  }

  #showFigure(demo, visible, time) {
    if (!this.#figure) return;
    const { root, racket } = this.#figure;
    root.visible = Boolean(visible && demo?.frames.length);
    if (!root.visible) return;
    const exact = (time / demo.step) % demo.frames.length;
    const a = demo.frames[Math.floor(exact)], b = demo.frames[(Math.floor(exact) + 1) % demo.frames.length];
    const share = exact - Math.floor(exact);
    const n = a.map((v, i) => v + (b[i] - v) * share);
    racket.visible = true;
    racket.quaternion.slerpQuaternions(new Quaternion(...a.slice(0, 4)), new Quaternion(...b.slice(0, 4)), share);
    racket.position.set(n[4], n[5], n[6]);
    this.#placeBody(this.#figure, n.slice(7), demo.radii);
  }

  /** Numbers: head, then both ends of every bone. */
  #placeBody({ head, bones }, n, radii) {
    head.position.set(n[0], n[1], n[2]);
    const up = new Vector3(0, 1, 0);
    bones.forEach((bone, i) => {
      const from = new Vector3(...n.slice(3 + i * 6, 6 + i * 6)), line = new Vector3(...n.slice(6 + i * 6, 9 + i * 6)).sub(from);
      const length = line.length();
      bone.position.copy(from);
      bone.scale.set(radii[i], length, radii[i]);
      bone.quaternion.setFromUnitVectors(up, line.normalize());
    });
  }

  /** The live player seen by the racket phone's camera. */
  #showPlayer(body) {
    if (!this.#player) return;
    this.#player.root.visible = Boolean(body);
    this.#player.racket.visible = false;
    if (body) this.#placeBody(this.#player, body, BODY_RADII);
  }

  #showTarget(target) {
    const key = JSON.stringify(target ?? null);
    if (key === this.#targetKey) return;
    this.#targetKey = key;
    if (this.#target) this.#scene.remove(this.#target);
    this.#target = null;
    if (!target) return;
    const { x, z, halfWidth: w, halfDepth: d } = target;
    const root = new Group();
    const add = (size, position, opacity) => {
      const mesh = new Mesh(new BoxGeometry(...size), new MeshBasicMaterial({ color: 0xf2d58a, transparent: true, opacity }));
      mesh.position.set(...position);
      root.add(mesh);
    };
    add([2 * w, 0.01, 2 * d], [x, 0.016, z], 0.3);
    for (const s of [-1, 1]) {
      add([2 * w, 0.02, 0.12], [x, 0.02, z + s * d], 1);
      add([0.12, 0.02, 2 * d], [x + s * w, 0.02, z], 1);
    }
    this.#target = root;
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
    this.#size = [width, height];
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

    const { state, setup } = receiver;
    const lesson = state?.lesson && !state.lesson.isFinished ? state.lesson : null;
    this.#showTarget(lesson?.target);
    this.#showFigure(receiver.demo, state?.showsDemo, time);
    this.#showPlayer(receiver.body(time));
    const second = state?.rally?.second;
    if (this.#second) {
      this.#second.visible = Boolean(second);
      if (second) {
        const q = second.orientation;
        this.#second.quaternion.slerp(new Quaternion(q.x, q.y, q.z, q.w), 1 - Math.exp(-elapsed * 40));
        this.#second.position.lerp(new Vector3(...second.hand), 1 - Math.exp(-elapsed * 40));
      }
    }

    const shot = receiver.visibleShot;
    const flying = shot && ballPosition(shot, time);
    const position = flying || tossPosition(state?.toss, time);
    this.ball.visible = Boolean(position);
    if (position) this.ball.position.set(...position);
    const flown = [];
    if (flying) {
      const end = Math.min(time, shot.hitTime + (shot.points.length - 1) * shot.step);
      for (let i = 0; i < 140; i++) flown.push(new Vector3(...ballPosition(shot, shot.hitTime + (end - shot.hitTime) * i / 139)));
    }
    this.#place(this.ballTrail, flown);
    this.mark.visible = Boolean(shot?.landing && time >= shot.hitTime + shot.bounceTime);
    if (this.mark.visible) {
      this.mark.position.set(shot.landing[0], 0.02, shot.landing[2]);
      this.mark.material.color.set(shot.outcome === 'good' ? 0x4fd98c : 0xe35d6a);
    }
    this.#moveCamera(state?.rally ? null : flying, elapsed, lesson?.lesson === 'shadow' || state?.closeUp ? 'coach' : this.view, setup?.handedness);
    if (state?.rally) this.#drawBoth(); else this.#drawOne();
  }

  #drawOne() {
    const [width, height] = this.#size;
    this.renderer.setScissorTest(false);
    this.renderer.setViewport(0, 0, width, height);
    this.#camera.aspect = width / height;
    this.#camera.updateProjectionMatrix();
    this.renderer.render(this.#scene, this.#camera);
  }

  /** Each player from behind: side by side on wide screens, one above the other on tall ones. */
  #drawBoth() {
    const [width, height] = this.#size;
    const wide = width >= height;
    const w = wide ? width / 2 : width, h = wide ? height : height / 2;
    this.#secondCamera.position.set(-this.#eye.x, this.#eye.y, -this.#eye.z);
    this.#secondCamera.lookAt(-this.#target3.x, this.#target3.y, -this.#target3.z);
    this.renderer.setScissorTest(true);
    [[this.#camera, 0, wide ? 0 : h], [this.#secondCamera, wide ? w : 0, 0]].forEach(([camera, x, y]) => {
      camera.fov = w >= h ? 46 : 58;
      camera.aspect = w / h;
      camera.updateProjectionMatrix();
      this.renderer.setViewport(x, y, w, h);
      this.renderer.setScissor(x, y, w, h);
      this.renderer.render(this.#scene, camera);
    });
  }

  #moveCamera(ball, elapsed, view, handedness) {
    let eye = [0, 2.6, 16.2], target = [0, 0.6, 2];
    if (view === 'coach') { const x = handedness === 'left' ? 0.35 : -0.35; eye = [x, 2, this.#size[0] < this.#size[1] ? 17.6 : 15.6]; target = [x, 1.05, 11.8]; }
    else if (view === 'side') { eye = [27, 12, 0]; target = [0, 0, 0]; }
    else if (view === 'top') { eye = [0, 34, 1]; target = [0, 0, 0]; }
    else if (view === 'ball' && ball) { eye = [ball[0] * 0.7, Math.max(ball[1], 0.5) + 1.6, ball[2] + 5.5]; target = ball; }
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
    this.#target3.lerp(wantedTarget, share);
    this.#camera.position.copy(this.#eye);
    this.#camera.lookAt(this.#target3);
  }
}
