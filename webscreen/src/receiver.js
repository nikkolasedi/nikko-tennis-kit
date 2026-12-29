// Same rules as ScreenReceiver in the app: match the clocks, then draw a moment late so
// uneven network delays don't show.
const DELAY = 0.05;
const TRAIL = 0.6;

export class Receiver {
  setup = null; state = null; shot = null; demo = null;
  #history = []; #offset = Infinity; #lastArrival = null;

  receive(message, now) {
    if (message.setup) this.setup = message.setup;
    if (message.shot) this.shot = message.shot;
    if (message.demo) this.demo = message.demo;
    const state = message.state;
    if (!state) return;
    if (this.state && state.time < this.state.time - 1) { this.#history = []; this.#offset = Infinity; }
    this.state = state;
    this.#history.push(state);
    this.#history = this.#history.filter((s) => state.time - s.time <= 1.5);
    const elapsed = this.#lastArrival === null ? 0 : now - this.#lastArrival;
    this.#offset = Math.min(this.#offset + elapsed * 0.001, now - state.time);
    this.#lastArrival = now;
  }

  /** Racket time now, without the drawing delay. */
  clock(now) { return now - this.#offset; }
  drawTime(now) { return this.clock(now) - DELAY; }
  isStale(now) { return this.#lastArrival === null || now - this.#lastArrival > 1.5; }

  /** The two states around a time and how far it is between them. */
  around(time) {
    if (!this.state?.orientation) return null;
    const h = this.#history;
    const after = h.find((s) => s.time >= time) ?? h.at(-1);
    const before = h.findLast?.((s) => s.time <= time) ?? h[0];
    if (!before?.orientation || !after?.orientation) return null;
    const span = after.time - before.time;
    return { before, after, share: span > 0 ? Math.min(Math.max((time - before.time) / span, 0), 1) : 0 };
  }

  /** The live player between the two pictures around a time. */
  body(time) {
    if (!this.state?.body) return null;
    const h = this.#history.filter((s) => s.body);
    const after = h.find((s) => s.time >= time) ?? h.at(-1);
    const before = h.findLast?.((s) => s.time <= time) ?? h[0];
    const span = after.time - before.time;
    const share = span > 0 ? Math.min(Math.max((time - before.time) / span, 0), 1) : 0;
    return before.body.map((v, i) => v + (after.body[i] - v) * share);
  }

  trail(time) {
    return this.#history.filter((s) => s.orientation && s.time <= time && time - s.time < TRAIL);
  }

  get visibleShot() { return this.shot && this.state?.shotID === this.shot.id ? this.shot : null; }
}

export function ballPosition(shot, time) {
  if (time < shot.hitTime || !shot.points.length) return null;
  const exact = (time - shot.hitTime) / shot.step;
  const i = Math.min(Math.floor(exact), shot.points.length - 1);
  const a = shot.points[i], b = shot.points[i + 1];
  return b ? a.map((v, k) => v + (b[k] - v) * (exact - i)) : a;
}

/** The tossed ball rises, stands still on the last beep and falls. Same as BallToss in the app. */
export function tossPosition(toss, time) {
  const RISE = 0.4;
  if (!toss || time < toss.apexTime - RISE) return null;
  const since = time - toss.apexTime;
  return [toss.apex[0], Math.max(toss.apex[1] - 9.80665 / 2 * since * since, 0.033), toss.apex[2]];
}

/** Racket time at which the result is known. */
export function decidedTime(shot) {
  const end = shot.hitTime + (shot.points.length - 1) * shot.step;
  return Math.min(shot.hitTime + (shot.bounceTime ?? Infinity), end);
}
