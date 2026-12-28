import { Receiver, decidedTime } from './receiver.js';
import { CourtScene } from './scene.js';

const $ = (id) => document.getElementById(id);
const canvas = document.body.insertBefore(document.createElement('canvas'), document.body.firstChild);
const seconds = () => performance.now() / 1000;
const receiver = new Receiver();
let code = new URLSearchParams(location.search).get('code') ?? '';
let connected = false;

let scene;
try {
  scene = new CourtScene(canvas);
} catch {
  $('message').textContent = 'This browser can\'t show 3D graphics. Please try another browser or device.';
}

function askForCode(text) {
  $('login').hidden = false;
  $('message').textContent = text;
  $('overlay').hidden = false;
  $('code').focus();
}

function connect() {
  $('login').hidden = true;
  $('message').textContent = 'Connecting to the racket…';
  const socket = new WebSocket(`ws://${location.hostname}:${document.body.dataset.port}`);
  let denied = false;
  // Without this, a phone that has gone to sleep would leave the page waiting for minutes.
  const timeout = setTimeout(() => socket.close(), 5000);
  socket.onopen = () => { clearTimeout(timeout); socket.send(JSON.stringify({ code })); };
  socket.onmessage = (event) => {
    let message;
    try { message = JSON.parse(event.data); } catch { return; }
    if (message.denied) { denied = true; return; }
    connected = true;
    receiver.receive(message, seconds());
    if (message.setup) scene.setGeometry(message.setup.geometry);
  };
  socket.onclose = () => {
    clearTimeout(timeout);
    connected = false;
    if (denied) { askForCode('That code didn\'t work. The code changes when the racket app restarts.'); return; }
    setTimeout(connect, 1000);
  };
}

$('login').addEventListener('submit', (event) => {
  event.preventDefault();
  code = $('code').value.trim();
  connect();
});

for (const button of document.querySelectorAll('[data-view]')) {
  button.addEventListener('click', () => {
    scene.setView(button.dataset.view);
    for (const other of document.querySelectorAll('[data-view]')) other.setAttribute('aria-pressed', String(other === button));
  });
}

if (document.documentElement.requestFullscreen) {
  $('full').hidden = false;
  $('full').addEventListener('click', () => {
    (document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen()).catch(() => {});
  });
}

function setText(id, text) {
  const element = $(id);
  element.hidden = text === null;
  if (text !== null && element.textContent !== text) element.textContent = text;
}

function showLesson(lesson) {
  $('lesson').hidden = !lesson;
  if (!lesson) return;
  setText('lessonTitle', lesson.isFinished ? 'Lesson complete' : lesson.title);
  setText('lessonCount', lesson.isFinished ? '✓' : `${lesson.count}/${lesson.needed}`);
  $('lessonProgress').max = lesson.needed;
  $('lessonProgress').value = lesson.isFinished ? lesson.needed : lesson.count;
  setText('lessonText', lesson.instruction);
  const checks = lesson.checks.map((check) => `${check.error <= 1}${check.title}`).join();
  if (checks !== $('lessonChecks').dataset.key) {
    $('lessonChecks').dataset.key = checks;
    $('lessonChecks').replaceChildren(...lesson.checks.map((check) => {
      const item = document.createElement('li');
      item.textContent = check.title;
      item.className = check.error <= 1 ? 'ok' : '';
      return item;
    }));
  }
}

function updateLabels(now) {
  const { state } = receiver;
  const stale = !connected || receiver.isStale(now);
  if (!$('login').hidden) return;
  $('overlay').hidden = !stale;
  if (stale) {
    $('message').textContent = connected || state
      ? 'Waiting for the racket. Open Train on the racket iPhone.' : 'Connecting to the racket…';
    return;
  }
  const clock = receiver.clock(now), shot = receiver.visibleShot;
  const { lesson, rally } = state;
  $('score').parentElement.hidden = Boolean(lesson || rally);
  $('score').textContent = `${state.ballsIn}/${state.balls}`;
  showLesson(lesson);
  $('rally').hidden = !rally;
  $('divider').hidden = !rally;
  for (const button of document.querySelectorAll('[data-view]')) button.hidden = Boolean(rally);
  if (rally) {
    $('points1').textContent = rally.score.host;
    $('points2').textContent = rally.score.guest;
    const wide = innerWidth >= innerHeight;
    Object.assign($('divider').style, wide ? { left: '50%', top: 0, width: '6px', height: '100%', marginLeft: '-3px', marginTop: 0 }
      : { top: '50%', left: 0, height: '6px', width: '100%', marginTop: '-3px', marginLeft: 0 });
  }
  setText('count', state.countdown ? String(state.countdown) : null);
  setText('hint', state.hint);
  $('beats').hidden = !state.beats;
  state.beats?.forEach((due, i) => $('beats').children[i]?.classList.toggle('on', clock >= due && clock < due + 0.5));

  const decided = shot && !rally && receiver.drawTime(now) >= decidedTime(shot);
  if (decided) {
    setText('result', shot.title);
    $('result').style.color = shot.outcome === 'good' ? 'var(--good)' : 'var(--bad)';
    const parts = [`${Math.round(shot.speed)} km/h`];
    if (shot.peak >= 5) parts.push(`${Math.round(shot.peak)} m high`);
    else if (shot.distance != null) parts.push(`${shot.distance.toFixed(1)} m`);
    if (shot.assisted) parts.push('with assist');
    setText('details', parts.join(' · '));
  } else if (state.missed) {
    setText('result', 'No swing');
    $('result').style.color = 'var(--warn)';
    setText('details', null);
  } else {
    setText('result', null);
    setText('details', null);
  }
}

if (scene) {
  const resize = () => scene.resize(innerWidth, innerHeight);
  addEventListener('resize', resize);
  resize();
  let last = seconds();
  const frame = () => {
    const now = seconds();
    scene.draw(receiver, receiver.drawTime(now), Math.min(now - last, 0.1));
    updateLabels(now);
    last = now;
    requestAnimationFrame(frame);
  };
  requestAnimationFrame(frame);
  if (/^\d{6}$/.test(code)) connect(); else askForCode('');
}
