// The frog. It lives in one fixed layer and sits on whatever is marked data-perch.
// data-perch is where along the top edge it sits (0 to 1). data-perch-size sets its size there.
// data-catch marks somewhere it only goes when thrown. data-perch-bottom stands it on the element's lower edge, beside its text, data-perch-drop lowers it by a share of the height, and data-perch-still stops it giving way.
// As the page scrolls it hops to the next perch. It can be clicked, or picked up and thrown.
(() => {
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const FEET = 0.86;
  const small = () => innerWidth < 720;
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
  const lerp = (a, b, t) => a + (b - a) * t;

  const node = document.createElement('div');
  node.className = 'frog';
  node.setAttribute('aria-hidden', 'true');
  node.innerHTML = `<svg viewBox="0 0 100 100" width="100%" height="100%">
    <mask id="frog-eyes" maskUnits="userSpaceOnUse" x="0" y="0" width="100" height="100">
      <rect width="100" height="100" fill="#fff"/>
      <ellipse class="l" cx="29" cy="36" rx="6.5" ry="6.5" fill="#000"/>
      <ellipse class="r" cx="71" cy="36" rx="6.5" ry="6.5" fill="#000"/>
    </mask>
    <g mask="url(#frog-eyes)" fill="currentColor">
      <circle cx="29" cy="36" r="19"/><circle cx="71" cy="36" r="19"/>
      <path d="M6 76a44 40 0 0 1 88 0a10 10 0 0 1-10 10H16a10 10 0 0 1-10-10Z"/>
    </g></svg>`;
  const say = document.createElement('div');
  say.className = 'frog-says';
  say.setAttribute('aria-hidden', 'true');
  document.body.append(node, say);
  const eyeL = node.querySelector('.l'), eyeR = node.querySelector('.r');

  // How it moves. One gravity for every hop, so they all share the same weight. Lengths are pixels, times are seconds.
  const GRAVITY = 3400, CROUCH = 0.085, STEP = 1 / 120, MAX_SIDEWAYS = 2400;
  const SPRING = 30, DAMPING = 0.38;
  const NAV = 64;

  const state = {
    x: innerWidth - 60, y: innerHeight - 8, size: 56, vx: 0, vy: 0,
    mode: 'sit', perch: null, pinned: null, thrown: null, plan: null,
    squash: 0, squashV: 0, tilt: 0, spin: 0, spinRate: 0, offX: 0, offY: 0,
    look: { x: 0, y: 0 }, lookTo: { x: 0, y: 0 }, open: 1,
    blinkAt: 2, lastActive: 0,
  };
  let now = 0;

  // The highest its feet may go with all of it still showing below the nav bar.
  const ceiling = size => NAV + size * FEET + 4;
  const clampX = (x, size) => clamp(x, size * 0.62, innerWidth - size * 0.62);
  const clampY = (y, size) => clamp(y, ceiling(size), innerHeight - 2);

  // Where a perch's feet go on screen. With no perch, it waits on the bottom edge of the window, in the margin.
  function spot(perch) {
    if (!perch || !perch.isConnected) { const size = small() ? 30 : 48; return { x: innerWidth - size * 0.62, y: innerHeight - 2, size }; }
    const r = perch.getBoundingClientRect();
    const size = +(perch.dataset.perchSize || 0) * (small() ? 0.72 : 1) || (small() ? 40 : 56);
    const inset = Math.min(size * 0.55, r.width / 2);
    const fx = parseFloat(perch.dataset.perch);
    return { x: clamp(r.left + r.width * (isNaN(fx) ? 0.5 : fx), r.left + inset, r.right - inset), y: 'perchBottom' in perch.dataset ? r.bottom - 5 : r.top + 1 + r.height * (+perch.dataset.perchDrop || 0), size, width: r.width };
  }

  // Whether the whole frog would show, sitting there, inside the part of the window given.
  function fits(el, margin = 0) {
    if (!el || !el.isConnected) return false;
    const p = spot(el);
    return p.width > 0 && p.y >= ceiling(p.size) + margin && p.y <= innerHeight - 2 - margin;
  }

  // The perch nearest the middle of the window. It stays put until its perch is about to leave.
  function choose() {
    if (state.pinned && fits(state.pinned)) return state.pinned;
    if (state.thrown && fits(state.thrown)) return state.thrown;
    state.thrown = null;
    if (fits(state.perch) && !state.perch.hasAttribute('data-perch-off')) return state.perch;
    let best = null, bestScore = Infinity;
    for (const el of document.querySelectorAll('[data-perch]:not([data-perch-off]):not([data-catch])')) {
      if (!fits(el, innerHeight * 0.08)) continue;
      const score = Math.abs(spot(el).y - innerHeight * 0.52);
      if (score < bestScore) { bestScore = score; best = el; }
    }
    return best;
  }

  // Crouch first. The hop itself is worked out at the moment it leaves the ground.
  function jump(to, o = {}) {
    state.lastActive = now;
    const from = state.perch;
    state.perch = to;
    if (reduced) return;
    state.plan = { from, rise: o.height, flip: o.flip || 0, leaveAt: now + (o.noCrouch ? 0 : CROUCH), keep: !!o.noCrouch };
    state.mode = o.noCrouch ? 'air' : 'crouch';
    if (o.noCrouch) launch();
  }

  function launch() {
    const plan = state.plan, target = aim();
    state.mode = 'air';
    // A frog whose perch has gone off the screen comes back in at the nearest edge.
    state.x = clampX(state.x, state.size);
    state.y = clampY(state.y, state.size);
    const distance = Math.hypot(target.x - state.x, target.y - state.y);
    const rise = plan.rise ?? clamp(34 + distance * 0.24, 34, 230);
    const top = Math.min(Math.max(ceiling(state.size), Math.min(state.y, target.y) - rise), target.y - 6, state.y - 6);
    const thrown = plan.keep && state.vy < 0 ? state.vy : 0;
    state.vy = Math.min(-Math.sqrt(2 * GRAVITY * (state.y - top)), thrown);
    state.vy = Math.max(state.vy, -Math.sqrt(2 * GRAVITY * Math.max(1, state.y - ceiling(state.size))));
    const time = timeToLand(target.y);
    if (!plan.keep) state.vx = (target.x - state.x) / time;
    state.spinRate = plan.flip * Math.PI * 2 / time;
    state.squashV += 2.4;
  }

  // Where it's heading, kept inside the window even while the page carries the perch away.
  function aim() {
    const p = spot(state.perch);
    return { x: clampX(p.x, p.size), y: clampY(p.y, p.size), size: p.size };
  }

  // Seconds until falling feet reach this height.
  const timeToLand = y => Math.max(0.016, (-state.vy + Math.sqrt(Math.max(0, state.vy * state.vy + 2 * GRAVITY * (y - state.y)))) / GRAVITY);

  // One small step in the air. The vertical part is plain gravity. The target can move, as the page scrolls or
  // when another perch is chosen, so sideways speed is worked out again each step and it still lands on it.
  function fly(dt) {
    const target = aim();
    // If the target has risen out of reach, it pushes off the air just enough. Nothing else changes its height.
    if (state.vy < 0 && state.y > target.y && state.y - state.vy * state.vy / (2 * GRAVITY) > target.y - 2) {
      state.vy = -Math.sqrt(2 * GRAVITY * (state.y - target.y + 12));
    }
    state.vy += GRAVITY * dt;
    state.y += state.vy * dt;
    // Thrown or boosted too hard, it stops at the top of the window and falls from there.
    if (state.y < ceiling(state.size)) { state.y = ceiling(state.size); state.vy = Math.max(state.vy, 0); }
    const remaining = timeToLand(target.y);
    const wanted = clamp((target.x - state.x) / remaining, -MAX_SIDEWAYS, MAX_SIDEWAYS);
    state.vx += (wanted - state.vx) * clamp(dt / Math.max(remaining * 0.35, dt), 0, 1);
    state.x += state.vx * dt;
    // The sides of the window are walls.
    const inside = clampX(state.x, state.size);
    if (inside !== state.x) { state.x = inside; state.vx *= -0.3; }
    state.size += (target.size - state.size) * (1 - Math.exp(-dt * 7));
    state.spin += state.spinRate * dt;
    state.tilt += (clamp(state.vx / 1900, -0.26, 0.26) * clamp(remaining / 0.16, 0, 1) - state.tilt) * (1 - Math.exp(-dt * 18));
    if (state.vy > 0 && state.y >= target.y) land(target);
  }

  function land(target) {
    const impact = state.vy;
    // Came down short, because the target moved late: it lands and hops again, as a frog would.
    if (Math.abs(state.x - target.x) > state.size * 0.5) {
      state.squashV -= Math.min(impact, 1500) * 0.0078;
      state.y = target.y;
      state.vx = 0;
      state.plan = { flip: 0, keep: false };
      state.spin = state.spinRate = 0;
      launch();
      return;
    }
    state.mode = 'sit';
    state.plan = null;
    // Any small sideways gap closes over the next few frames, so landing never snaps. Feet stop dead on the surface.
    state.offX = state.x - target.x;
    state.offY = 0;
    state.vx = state.vy = 0;
    state.spinRate = 0;
    state.spin = Math.atan2(Math.sin(state.spin), Math.cos(state.spin));
    state.squashV -= Math.min(impact, 1500) * 0.0078;
    const perch = state.perch;
    if (!perch || impact < 260) return;
    const ring = document.createElement('i');
    ring.className = 'frog-ring';
    ring.style.cssText = `left:${target.x}px;top:${target.y}px;width:${target.size * 1.5}px`;
    document.body.append(ring);
    ring.addEventListener('animationend', () => ring.remove());
    // What it lands on gives a little under its weight.
    if (!perch.hasAttribute('data-perch-still') && perch.animate) perch.animate(
      [{ transform: 'translateY(0)' }, { transform: 'translateY(3px)', offset: 0.28 }, { transform: 'translateY(0)' }],
      { duration: 340, easing: 'cubic-bezier(.3,.7,.3,1)', composite: 'add' });
  }

  // How squashed it is, as a spring: crouching, stretching in the air and landing all flow into each other.
  function bounce(dt, rest) {
    state.squashV += (-SPRING * SPRING * (state.squash - rest) - 2 * DAMPING * SPRING * state.squashV) * dt;
    state.squash = clamp(state.squash + state.squashV * dt, -0.32, 0.26);
  }

  function step(dt) {
    let rest = 0;
    if (state.mode === 'crouch') {
      rest = -0.24;
      // It crouches where it is, riding what it's sitting on, not where it's about to go.
      if (fits(state.plan.from)) { const p = spot(state.plan.from); state.x = p.x; state.y = p.y; }
      if (now >= state.plan.leaveAt) launch();
    } else if (state.mode === 'air') {
      rest = clamp(Math.abs(state.vy) / 7500, 0, 0.2);
      fly(dt);
    } else if (state.mode === 'held') {
      const before = { x: state.x, y: state.y }, k = 1 - Math.exp(-dt * 26);
      state.x = clampX(lerp(state.x, state.hold.x, k), state.size);
      state.y = clampY(lerp(state.y, state.hold.y, k), state.size);
      state.vx = lerp(state.vx, (state.x - before.x) / dt, 0.1);
      state.vy = lerp(state.vy, (state.y - before.y) / dt, 0.1);
      state.tilt += (clamp(state.vx * 0.0003, -0.5, 0.5) - state.tilt) * (1 - Math.exp(-dt * 18));
      rest = clamp(Math.hypot(state.vx, state.vy) / 16000, 0, 0.18);
    } else {
      const p = spot(state.perch), fade = Math.exp(-dt * 26);
      state.offX *= fade; state.offY *= fade;
      state.x = p.x + state.offX; state.y = p.y + state.offY;
      state.size += (p.size - state.size) * (1 - Math.exp(-dt * 10));
      const settle = Math.exp(-dt * 20);
      state.tilt *= settle; state.spin *= settle;
    }
    bounce(dt, rest);
  }

  let tick = 0, carry = 0;
  function frame(ms) {
    const previous = now;
    now = ms / 1000;
    const dt = Math.min(0.05, now - previous);

    // A perch that has left the window can't wait for the next look round.
    if (state.mode !== 'held' && (++tick % 6 === 0 || (state.perch && !fits(state.perch)))) {
      const next = choose();
      if (next !== state.perch) {
        if (state.mode === 'sit') jump(next);
        else state.perch = next;
      }
    }

    carry += dt;
    while (carry >= STEP) { step(STEP); carry -= STEP; }

    // At rest it breathes, barely. Thinner as it stretches and wider as it squashes, so it keeps its volume.
    const breath = reduced || state.mode !== 'sit' ? 0 : Math.sin(now * 1.7) * 0.012;
    const sy = 1 + state.squash + breath, sx = 1 - (state.squash + breath) * 0.72;

    // Eyes follow the pointer. Off the ground they look where they're going.
    const k = 1 - Math.exp(-dt * 14);
    const speed = Math.hypot(state.vx, state.vy) || 1;
    const look = state.mode === 'air' ? { x: state.vx / speed, y: state.vy / speed } : state.lookTo;
    state.look.x = lerp(state.look.x, look.x, k);
    state.look.y = lerp(state.look.y, look.y, k);
    if (now > state.blinkAt) state.blinkAt = now + 2.6 + Math.random() * 3.6;
    const toBlink = state.blinkAt - now;
    const blink = now > state.blinkAt - 0.14 && toBlink < 0.14 ? Math.abs(toBlink - 0.07) / 0.07 : 1;
    const asleep = state.mode === 'sit' && now - state.lastActive > 24;
    state.open = lerp(state.open, asleep ? 0.07 : blink, asleep ? 0.05 : 0.5);
    for (const [eye, cx] of [[eyeL, 29], [eyeR, 71]]) {
      eye.setAttribute('cx', cx + state.look.x * 5.5);
      eye.setAttribute('cy', 36 + state.look.y * 5.5);
      eye.setAttribute('ry', Math.max(0.5, 6.5 * state.open));
    }

    // Squash from the feet, but turn around the middle of the body, as anything thrown does.
    const s = state.size, middle = s * 0.42;
    node.style.width = node.style.height = s + 'px';
    node.style.transform = `translate(${state.x}px,${state.y}px) translate(0,${-middle}px) rotate(${state.tilt + state.spin}rad) translate(0,${middle}px) scale(${sx},${sy}) translate(${-s / 2}px,${-s * FEET}px)`;
    const half = say.offsetWidth / 2 + 6;
    say.style.transform = `translate(${clamp(state.x, half, innerWidth - half)}px,${Math.max(NAV + say.offsetHeight + 8, state.y - s * FEET - 12)}px) translate(-50%,-100%)`;

    // White on green and on black, like the app icon.
    if (tick % 10 === 0) {
      const under = document.elementsFromPoint(clamp(state.x, 0, innerWidth - 1), clamp(state.y + 6, 0, innerHeight - 1)).find(el => el !== node && !node.contains(el));
      const onDark = under && under.closest && under.closest('[data-frog]');
      node.style.color = onDark ? onDark.dataset.frog : '';
    }
    requestAnimationFrame(frame);
  }

  // --- Being played with ------------------------------------------------------------------
  const LINES = ['ribbit', 'Try throwing me', 'ribbit'];
  let lineIndex = 0, sayTimer, clicks = 0, audio;
  function speak(text) {
    say.textContent = text;
    say.classList.add('on');
    clearTimeout(sayTimer);
    sayTimer = setTimeout(() => say.classList.remove('on'), 1700);
  }
  function blip() {
    try {
      audio = audio || new AudioContext();
      const osc = audio.createOscillator(), gain = audio.createGain(), t = audio.currentTime;
      osc.type = 'triangle';
      osc.frequency.setValueAtTime(190, t);
      osc.frequency.exponentialRampToValueAtTime(420, t + 0.09);
      osc.frequency.exponentialRampToValueAtTime(170, t + 0.17);
      gain.gain.setValueAtTime(0.0001, t);
      gain.gain.exponentialRampToValueAtTime(0.09, t + 0.02);
      gain.gain.exponentialRampToValueAtTime(0.0001, t + 0.2);
      osc.connect(gain).connect(audio.destination);
      osc.start(t); osc.stop(t + 0.22);
    } catch { /* A frog can be silent. */ }
  }
  function hopInPlace(o = {}) {
    if (state.mode !== 'sit' || reduced) return;
    jump(state.perch, { height: o.height ?? 70, flip: o.flip || 0 });
  }

  let press = null;
  node.addEventListener('pointerdown', e => {
    e.preventDefault();
    node.setPointerCapture(e.pointerId);
    press = { x: e.clientX, y: e.clientY, at: now, moved: false };
  });
  node.addEventListener('pointermove', e => {
    if (!press) return;
    if (!press.moved && Math.hypot(e.clientX - press.x, e.clientY - press.y) > 5) {
      press.moved = true;
      state.mode = 'held';
      state.plan = null;
      state.vx = state.vy = state.spinRate = state.offX = state.offY = 0;
      state.hold = { x: state.x, y: state.y };
      node.classList.add('held');
    }
    if (press.moved) state.hold = { x: e.clientX, y: e.clientY + state.size * 0.4 };
  });
  node.addEventListener('pointerup', () => {
    if (!press) return;
    const moved = press.moved;
    press = null;
    node.classList.remove('held');
    state.lastActive = now;
    if (!moved) {
      clicks += 1;
      blip();
      speak(LINES[lineIndex++ % LINES.length]);
      hopInPlace({ height: 96, flip: clicks % 3 === 0 ? (Math.random() < 0.5 ? 1 : -1) : 0 });
      return;
    }
    state.vx = clamp(state.vx, -MAX_SIDEWAYS, MAX_SIDEWAYS);
    state.vy = clamp(state.vy, -2200, 1600);
    // Thrown: it lands on whichever perch is nearest to where it was heading.
    const aimX = state.x + state.vx * 0.22, aimY = state.y + state.vy * 0.22;
    let best = null, bestDistance = Infinity;
    for (const el of document.querySelectorAll('[data-perch]:not([data-perch-off]), [data-catch]')) {
      if (!fits(el)) continue;
      const p = spot(el), distance = Math.hypot(p.x - aimX, p.y - aimY);
      if (distance < bestDistance) { bestDistance = distance; best = el; }
    }
    state.thrown = state.pinned ? null : best;
    blip();
    jump(state.pinned || best, { noCrouch: true, flip: Math.abs(state.vx) > 1400 ? Math.sign(state.vx) : 0 });
  });
  node.addEventListener('pointercancel', () => {
    press = null;
    node.classList.remove('held');
    if (state.mode === 'held') jump(choose(), { noCrouch: true });
  });

  addEventListener('pointermove', e => {
    state.lastActive = now;
    const dx = e.clientX - state.x, dy = e.clientY - (state.y - state.size * 0.5), d = Math.hypot(dx, dy) || 1;
    const reach = clamp(d / 110, 0, 1);
    state.lookTo = { x: (dx / d) * reach, y: (dy / d) * reach };
  }, { passive: true });
  addEventListener('scroll', () => { state.lastActive = now; }, { passive: true });

  // Hovering something marked data-hop calls the frog over to it.
  let hoverTimer, leaveTimer;
  if (matchMedia('(hover: hover)').matches && !reduced) {
    document.addEventListener('pointerover', e => {
      const el = e.target.closest && e.target.closest('[data-hop]');
      if (!el || el === state.hovered) return;
      clearTimeout(hoverTimer); clearTimeout(leaveTimer);
      hoverTimer = setTimeout(() => {
        if (state.mode === 'held' || state.locked) return;
        state.hovered = el;
        state.pinned = el;
      }, 110);
    });
    document.addEventListener('pointerout', e => {
      const el = e.target.closest && e.target.closest('[data-hop]');
      if (!el || (e.relatedTarget && el.contains(e.relatedTarget))) return;
      clearTimeout(hoverTimer); clearTimeout(leaveTimer);
      leaveTimer = setTimeout(() => {
        if (state.hovered && !state.locked) state.pinned = null;
        state.hovered = null;
      }, 700);
    });
  }

  window.Frog = {
    // A pin holds the frog on something until it's released, as the story and Make room do.
    pin(el) { state.locked = !!el; state.pinned = el; state.lastActive = now; },
    hop: hopInPlace,
    say: speak,
  };

  state.perch = null;
  requestAnimationFrame(t => { now = t / 1000; state.perch = choose(); const s = spot(state.perch); state.x = s.x; state.y = s.y; state.size = s.size; requestAnimationFrame(frame); });
})();
