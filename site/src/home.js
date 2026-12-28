(() => {
  const $ = (s, root = document) => root.querySelector(s);
  const $$ = (s, root = document) => [...root.querySelectorAll(s)];
  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const lerp = (a, b, t) => a + (b - a) * t;
  const ease = t => t * t * (3 - 2 * t);
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const SYSTEMS = window.HOP_SYSTEMS, ROOT = window.HOP_ROOT;
  const onColor = hex => {
    const [r, g, b] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16));
    return (0.299 * r + 0.587 * g + 0.114 * b) / 255 > 0.66 ? '#1d1d1f' : '#fff';
  };

  // --- Hero: the app's own sentence and drive bar, and they work ----------------------------
  const DISK = 476, USED = 180, INSTALLER = 8, MIN = 25, MAX = DISK - USED - INSTALLER - 12;
  const hero = { system: SYSTEMS[0], gb: 120, touched: false };
  let readyHook = null;
  const bar = $('#hero-bar'), handle = $('#hero-handle');
  const picker = $('#picker'), menu = $('#picker-menu');

  function paintHero() {
    const { system, gb } = hero;
    const free = DISK - USED - INSTALLER - gb;
    $('#hero-free').style.flexGrow = free;
    $('#hero-used').style.flexGrow = USED;
    $('#hero-linux').style.flexGrow = gb;
    $('#hero-linux').style.background = system.color;
    $('#hero-linux').style.color = onColor(system.color);
    $('#hero-installer').style.background = system.color;
    $('#hero-linux-name').textContent = system.name;
    $('#hero-linux-gb').textContent = `${gb} GB`;
    $('#hero-win-free').textContent = `${free} GB free`;
    $('#hero-gb').textContent = `${gb} GB`;
    $('#picker-name').textContent = system.name;
    $('#picker-logo').src = `${ROOT}logos/${system.logo}.svg`;
    picker.style.setProperty('--brand', system.color);
    handle.setAttribute('aria-valuenow', gb);
    handle.setAttribute('aria-valuetext', `${gb} GB for ${system.name}`);
    $('#hero-linux').classList.toggle('tight', gb < 62);
    if (readyHook) readyHook();
  }

  function setSystem(system, fromUser) {
    if (fromUser) hero.touched = true;
    hero.system = system;
    paintHero();
    if (!reduced) $('#picker-name').animate([{ opacity: 0, transform: 'translateY(.22em)' }, { opacity: 1, transform: 'none' }], { duration: 380, easing: 'cubic-bezier(.2,.8,.2,1)' });
    if (window.Frog && heroVisible()) Frog.hop();
  }

  const heroVisible = () => $('#hero').getBoundingClientRect().bottom > innerHeight * 0.4;

  function openMenu(open) {
    menu.hidden = !open;
    picker.setAttribute('aria-expanded', open);
    if (open) { hero.touched = true; ($('[aria-selected="true"]', menu) || $('button', menu)).focus(); }
  }
  menu.innerHTML = SYSTEMS.map(s => `<button type="button" role="option" data-id="${s.id}" aria-selected="${s === hero.system}">
    <img src="${ROOT}logos/${s.logo}.svg" alt="" width="26" height="26"><span>${s.name}</span><small>${s.refused ? (s.replace ? 'Only to replace Windows' : 'Not offered yet') : s.note}</small></button>`).join('');
  picker.addEventListener('click', () => openMenu(menu.hidden));
  menu.addEventListener('click', e => {
    const b = e.target.closest('button');
    if (!b) return;
    $$('button', menu).forEach(x => x.setAttribute('aria-selected', x === b));
    setSystem(SYSTEMS.find(s => s.id === b.dataset.id), true);
    openMenu(false);
    picker.focus();
  });
  menu.addEventListener('keydown', e => {
    const items = $$('button', menu), i = items.indexOf(document.activeElement);
    if (e.key === 'ArrowDown') { e.preventDefault(); items[(i + 1) % items.length].focus(); }
    if (e.key === 'ArrowUp') { e.preventDefault(); items[(i - 1 + items.length) % items.length].focus(); }
    if (e.key === 'Escape') { openMenu(false); picker.focus(); }
  });
  document.addEventListener('pointerdown', e => {
    if (!menu.hidden && !menu.contains(e.target) && !picker.contains(e.target)) openMenu(false);
  });

  // The handle sits where Windows ends, and dragging left gives Linux more.
  function dragTo(clientX) {
    const r = bar.getBoundingClientRect();
    const fromRight = (r.right - clientX) / r.width * DISK;
    hero.gb = Math.round(clamp(fromRight - INSTALLER, MIN, MAX));
    hero.touched = true;
    paintHero();
  }
  handle.addEventListener('pointerdown', e => {
    e.preventDefault();
    handle.setPointerCapture(e.pointerId);
    handle.classList.add('dragging');
    handle.focus({ preventScroll: true });
  });
  handle.addEventListener('pointermove', e => { if (handle.hasPointerCapture(e.pointerId)) dragTo(e.clientX); });
  handle.addEventListener('pointerup', () => handle.classList.remove('dragging'));
  bar.addEventListener('pointerdown', e => {
    if (e.target.closest('#hero-handle')) return;
    dragTo(e.clientX);
    handle.setPointerCapture(e.pointerId);
    handle.classList.add('dragging');
  });
  handle.addEventListener('keydown', e => {
    const step = e.shiftKey ? 20 : 5;
    const moves = { ArrowLeft: step, ArrowUp: step, ArrowRight: -step, ArrowDown: -step };
    if (!(e.key in moves)) return;
    e.preventDefault();
    hero.gb = clamp(hero.gb + moves[e.key], MIN, MAX);
    hero.touched = true;
    paintHero();
  });

  paintHero();
  if (!reduced) {
    const tour = ['fedora', 'arch', 'zorin', 'ubuntu', 'omarchy', 'mint-cinnamon', 'cachyos', 'debian', 'elementary'];
    let at = 0;
    setInterval(() => {
      if (hero.touched || !heroVisible() || document.hidden) return;
      const next = tour[at++ % tour.length];
      setSystem(SYSTEMS.find(s => s.id === next));
    }, 3400);
  }

  // --- Story: the same disk, pinned, step by step -------------------------------------------
  const story = $('#story'), steps = $$('.story-step'), layers = $$('.story-visual');
  const seg = { win: $('#s-win'), gap: $('#s-gap'), inst: $('#s-inst'), lin: $('#s-lin') };
  const dots = $$('.story-dots i');
  const pins = [$('#iso-card'), seg.gap, seg.inst, $('#boot-next'), seg.lin];
  // Sizes in GB for each step. Between steps the bar moves with the scroll.
  const shapes = [
    { win: 465, gap: 0, inst: 0, lin: 0 }, { win: 345, gap: 120, inst: 0, lin: 0 },
    { win: 345, gap: 112, inst: 8, lin: 0 }, { win: 345, gap: 112, inst: 8, lin: 0 }, { win: 345, gap: 0, inst: 8, lin: 112 },
  ];
  let storyStep = -1, storyHeld = false;

  function paintStory() {
    const r = story.getBoundingClientRect();
    const span = r.height - innerHeight;
    const p = clamp(-r.top / span);
    const at = p * (steps.length - 1);
    const i = Math.min(steps.length - 1, Math.round(at));
    const a = Math.floor(at), b = Math.min(steps.length - 1, a + 1);
    // Each step holds, then moves quickly to the next, so the bar never drifts while you read.
    const t = ease(clamp((at - a - 0.3) / 0.4));
    for (const key of Object.keys(seg)) {
      const value = lerp(shapes[a][key], shapes[b][key], t);
      seg[key].style.flexGrow = value;
      seg[key].classList.toggle('gone', value < 0.5);
    }
    $('#s-win-size').textContent = `${Math.round(lerp(shapes[a].win, shapes[b].win, t))} GB`;
    const isoFill = clamp(p * (steps.length - 1) / 0.35);
    $('#iso-fill').style.transform = `scaleX(${isoFill})`;
    $('#iso-state').textContent = isoFill < 1 ? `${Math.round(isoFill * 4.1 * 10) / 10} of 4.1 GB` : 'Checksum matches';
    $('#iso-card').classList.toggle('done', isoFill >= 1);
    $('#copy-fill').style.setProperty('--fill', clamp((at - 1.6) / 0.8));
    if (i !== storyStep) {
      storyStep = i;
      steps.forEach((s, n) => s.classList.toggle('on', n === i));
      layers.forEach(l => l.classList.toggle('on', +l.dataset.step === i));
      dots.forEach((d, n) => d.classList.toggle('on', n <= i));
    }
    const inside = r.top < innerHeight * 0.3 && r.bottom > innerHeight * 0.6;
    if (window.Frog) {
      if (inside && (!storyHeld || storyHeld !== pins[i])) { Frog.pin(pins[i]); storyHeld = pins[i]; }
      else if (!inside && storyHeld) { Frog.pin(null); storyHeld = false; }
    }
  }

  // --- Scroll reveals -----------------------------------------------------------------------
  const io = new IntersectionObserver(entries => {
    for (const e of entries) if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); }
  }, { threshold: 0.12, rootMargin: '0px 0px -6% 0px' });
  $$('.rise').forEach(el => io.observe(el));

  // --- Make room, then the shrink tool ---------------------------------------------------
  // Act 1: Windows moves what it can, and still stops short. Act 2: hop's shrink tool does it from outside Windows.
  const room = $('#room'), mark = $('#room-mark'), roomBtn = $('#room-go');
  const usable = $('#room-usable'), status = $('#room-status'), stuckLabel = $('#room-stuck-label');
  const acts = [$('#act-1'), $('#act-2')];
  const USED_AT = 38, STUCK_AT = 90, HALF_AT = 82, FREE_GB = 92;
  const gbFor = at => Math.round((100 - at) / (100 - USED_AT) * FREE_GB);
  let roomRun = 0;
  const wait = ms => new Promise(r => setTimeout(r, ms));
  function setMark(at) {
    mark.style.left = at + '%';
    $('#room-stuck').style.width = Math.max(0, at - USED_AT) + '%';
    usable.textContent = `${gbFor(at)} GB`;
  }
  const slide = (from, to, dur) => new Promise(done => {
    const start = performance.now();
    const step = t => {
      const k = reduced ? 1 : clamp((t - start) / dur);
      setMark(lerp(from, to, 1 - Math.pow(1 - k, 3)));
      k < 1 ? requestAnimationFrame(step) : done();
    };
    requestAnimationFrame(step);
  });
  setMark(STUCK_AT);
  async function makeRoom() {
    const run = ++roomRun, speed = reduced ? 0.25 : 1;
    const say = async (text, ms = 820) => { status.textContent = text; await wait(ms * speed); return run === roomRun; };
    roomBtn.disabled = true;
    roomBtn.textContent = 'Making room';
    setMark(STUCK_AT);
    room.classList.remove('freed', 'act2');
    acts.forEach(a => a.classList.remove('on', 'done'));
    acts[0].classList.add('on');
    stuckLabel.textContent = "Stuck behind a file Windows can't move";
    if (window.Frog) Frog.pin(mark);
    if (!await say('Turning off hibernation')) return;
    if (!await say('Restarting')) return;
    status.textContent = 'Moving files';
    await slide(STUCK_AT, HALF_AT, 1100);
    if (run !== roomRun) return;
    if (!await say(`Windows let go of ${gbFor(HALF_AT) - gbFor(STUCK_AT)} GB, then got stuck`, 1500)) return;
    stuckLabel.textContent = 'Still stuck';
    acts[0].classList.replace('on', 'done');
    acts[1].classList.add('on');
    room.classList.add('act2');
    if (window.Frog) Frog.say('Hold my fly');
    if (!await say("Restarting into hop's shrink tool", 1100)) return;
    status.textContent = 'Shrinking from outside Windows';
    await slide(HALF_AT, USED_AT, 1500);
    if (run !== roomRun) return;
    if (!await say("Windows checks the drive")) return;
    if (!await say('Putting your settings back')) return;
    acts[1].classList.replace('on', 'done');
    room.classList.add('freed');
    status.textContent = 'usable. All of it.';
    roomBtn.disabled = false;
    roomBtn.textContent = 'Do it again';
    if (window.Frog) { Frog.pin(null); Frog.hop({ height: 110, dur: 0.6, flip: 1 }); }
  }
  roomBtn.addEventListener('click', makeRoom);
  new IntersectionObserver((entries, o) => {
    if (entries[0].isIntersecting) { o.disconnect(); setTimeout(makeRoom, 700); }
  }, { threshold: 0.65 }).observe($('#room-stage'));

  // --- Ready: the steps hop shows for the system picked at the top --------------------------
  // The short version of what hop's Ready screen says. The full steps are in the What to click guide.
  const UBUNTU = ['Pick your language and keyboard, then start the installer.', 'Choose <b>Install {NAME} alongside Windows</b>. It uses the {GB} GB hop set aside.', 'No such option? Choose <b>Manual installation</b>, select the free space and make an <b>ext4</b> partition at <b>/</b>.'];
  const STEPS = {
    ubuntu: UBUNTU, xubuntu: UBUNTU, 'ubuntu-budgie': UBUNTU, ubuntucinnamon: UBUNTU, edubuntu: UBUNTU, ubuntustudio: UBUNTU,
    elementary: ['Pick your language, then choose <b>Custom Install (Advanced)</b>.', 'Click <b>LINUXROOT</b>. Use it as Root (/), formatted as ext4.', 'Click <b>LINUXBOOT</b>. Use it as Boot (/boot/efi), as FAT32. Then <b>Install</b>.'],
    pop: ['Pick your language, then choose <b>Custom (Advanced)</b>.', 'Click <b>LINUXROOT</b>. Use it as Root (/), formatted as ext4.', 'Click <b>LINUXBOOT</b>. Use it as Boot (/boot/efi), as FAT32. Then <b>Install</b>.'],
    zorin: ['Click <b>Continue</b> until <b>Installation type</b>.', 'Click the big partition hop made, then <b>Change...</b>', 'Use it as <b>Ext4</b>, tick <b>Format</b>, mount it at <b>/</b>, then <b>Install Now</b>.'],
    mint: ['Open <b>Install Linux Mint</b> and make your account.', 'Choose <b>Manual Partitioning</b>. Never <b>Automated Installation</b>.', 'Right-click the big partition hop made, choose <b>Assign to /</b>, then <b>Next</b> and <b>Install</b>.'],
    fedora: ['On the welcome screen, choose <b>Not Now</b>, then open the install app.', 'Pick the drive with the space hop set aside.', 'Choose <b>Share disk with other operating systems</b>. Never <b>Use entire disk</b>.'],
    debian: ['Press Enter on <b>Live system</b>, then open <b>Install Debian</b>.', 'Choose <b>Manual partitioning</b>. Make an <b>ext4</b> partition at <b>/</b> in the free space.', 'Edit the <b>EFI System Partition</b>: mount it at <b>/boot/efi</b> and keep it.'],
    cachyos: ['Click <b>Launch installer</b>, and choose <b>GRUB</b> as the boot loader.', 'Choose <b>Manual partitioning</b>. Make an <b>ext4</b> partition at <b>/</b> in the free space.', 'Edit the <b>EFI System Partition</b>: mount it at <b>/boot/efi</b> and keep it.'],
    arch: ['Type <code>archinstall</code> and press Enter.', 'In <b>Disk configuration</b>, make an <b>ext4</b> partition at <b>/</b> in the free space.', 'Mount the EFI partition at <b>/boot/efi</b>, unformatted, and pick <b>Grub</b>.'],
    omarchy: ['Press <b>Return</b>, choose your keyboard and make your account.', 'Pick the disk Windows is on.', 'Choose <b>Free space install</b>. Not <b>Full disk install</b>: that erases Windows.'],
  };
  STEPS['mint-cinnamon'] = STEPS['mint-xfce'] = STEPS['mint-mate'] = STEPS.mint;
  STEPS.ultramarine = STEPS.fedora;
  STEPS['fedora-kde'] = ['In the Welcome Center window, click <b>Install to Hard Drive</b>.', ...STEPS.fedora.slice(1)];
  STEPS.nixos = ['The installer opens by itself. Choose <b>Manual partitioning</b>.', 'Edit <b>LINUXROOT</b>: format it as <b>ext4</b>, mounted at <b>/</b>.', 'Edit <b>LINUXBOOT</b>: keep it, mounted at <b>/boot</b>.'];
  const readySteps = $('#ready-steps'), copyBtn = $('#ready-copy');
  readyHook = () => {
    const { system, gb } = hero;
    $('#ready-name').textContent = system.name;
    $('#ready-logo').src = `${ROOT}logos/${system.logo}.svg`;
    $('#ready-sub').textContent = system.refused ? 'Not offered next to Windows yet' : `${gb} GB set aside on C:`;
    const steps = system.refused ? [`hop doesn't offer ${system.name} next to Windows yet. It hasn't been seen to start afterwards.`] : (STEPS[system.id] || UBUNTU);
    readySteps.innerHTML = steps.map(x => `<li>${x.replace('{GB}', gb).replace('{NAME}', system.name)}</li>`).join('');
    $('.app').style.setProperty('--brand', system.color);
  };
  readyHook();
  copyBtn.addEventListener('click', async () => {
    const text = `${hero.system.name}, ${hero.gb} GB\n` + $$('li', readySteps).map((li, i) => `${i + 1}. ${li.textContent}`).join('\n');
    try { await navigator.clipboard.writeText(text); } catch {}
    copyBtn.querySelector('span').textContent = 'Copied';
    copyBtn.classList.add('done');
    if (window.Frog) Frog.say('Got them');
    setTimeout(() => { copyBtn.querySelector('span').textContent = 'Copy steps'; copyBtn.classList.remove('done'); }, 1800);
  });

  // --- Your own ISO: read the disc's name, here in the browser -------------------------------
  // An ISO's name sits at byte 32808, 32 characters. hop itself looks at files inside, which says more; this is a peek.
  const LABELS = [
    [/^Linux Mint .*Xfce/i, 'mint-xfce'], [/^Linux Mint .*MATE/i, 'mint-mate'], [/^Linux Mint/i, 'mint-cinnamon'],
    [/^Zorin/i, 'zorin'], [/^elementary/i, 'elementary'], [/^Pop[_!]?OS/i, 'pop'], [/^Lubuntu/i, 'lubuntu'], [/^Xubuntu/i, 'xubuntu'],
    [/^Edubuntu/i, 'edubuntu'], [/^Ubuntu[- ]Unity/i, 'ubuntu-unity'], [/^Ubuntu[- ]Budgie/i, 'ubuntu-budgie'], [/^Ubuntu[- ]Cinnamon/i, 'ubuntucinnamon'],
    [/^Ubuntu[- ]Studio/i, 'ubuntustudio'], [/^Ubuntu[ -]\d/i, 'ubuntu'], [/^(d-live|Debian)/i, 'debian'], [/^Fedora-KDE/i, 'fedora-kde'], [/^Fedora/i, 'fedora'], [/^nixos-graphical/i, 'nixos'],
    [/^(Ultramarine|UM-)/i, 'ultramarine'], [/^OMARCHY/i, 'omarchy'], [/^CACHYOS/i, 'cachyos'], [/^ARCH_\d{6}/, 'arch'],
  ];
  const drop = $('#drop'), dropInput = $('#drop-input'), dropTitle = $('#drop-title'), dropText = $('#drop-text');
  const esc = t => t.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  function recognise(file, label) {
    const hit = LABELS.find(([re]) => re.test(label));
    const system = hit && SYSTEMS.find(s => s.id === hit[1]);
    drop.classList.remove('known', 'unknown');
    void drop.offsetWidth;
    if (system) {
      drop.classList.add('known');
      drop.style.setProperty('--brand', system.color);
      dropTitle.innerHTML = `<img src="${ROOT}logos/${system.logo}.svg" alt="" width="30" height="30"> ${esc(system.name)}`;
      dropText.innerHTML = `<code>${esc(file)}</code> says it's <b>${esc(label)}</b>.${system.refused ? ' hop doesn\'t offer it next to Windows yet.' : ` hop would give it ${esc(system.name)}'s own steps.`}`;
      setSystem(system, true);
      if (window.Frog) { Frog.say(system.refused ? 'Hmm, not yet' : 'Know that one!'); Frog.hop({ height: 90 }); }
    } else {
      drop.classList.add('unknown');
      dropTitle.textContent = label ? "Its name doesn't say" : "That doesn't look like an ISO";
      dropText.innerHTML = label
        ? `<code>${esc(file)}</code> calls itself <b>${esc(label)}</b>. hop looks deeper, at the files inside, when you open it there. Anything it still can't place gets the usual Ubuntu-style checks.`
        : `<code>${esc(file)}</code> has no disc name where an ISO keeps one.`;
    }
  }
  async function readIso(file) {
    try {
      const head = new Uint8Array(await file.slice(32768, 32768 + 72).arrayBuffer());
      const isIso = String.fromCharCode(...head.slice(1, 6)) === 'CD001';
      const label = isIso ? String.fromCharCode(...head.slice(40, 72)).replace(/\0/g, '').trim() : '';
      recognise(file.name, label);
    } catch { recognise(file.name, ''); }
  }
  dropInput.addEventListener('change', () => dropInput.files[0] && readIso(dropInput.files[0]));
  ['dragenter', 'dragover'].forEach(t => drop.addEventListener(t, e => { e.preventDefault(); drop.classList.add('over'); }));
  ['dragleave', 'drop'].forEach(t => drop.addEventListener(t, () => drop.classList.remove('over')));
  drop.addEventListener('drop', e => { e.preventDefault(); const f = e.dataTransfer.files[0]; if (f) readIso(f); });
  $$('.chip').forEach(c => c.addEventListener('click', () => {
    $$('.chip').forEach(x => x.setAttribute('aria-pressed', x === c));
    recognise(c.dataset.file, c.dataset.label);
  }));

  // --- Systems ------------------------------------------------------------------------------
  const cards = $$('.sys'), filters = $$('.filter');
  cards.forEach(card => {
    const pick = () => {
      const system = SYSTEMS.find(s => s.id === card.dataset.id);
      $$('button', menu).forEach(x => x.setAttribute('aria-selected', x.dataset.id === system.id));
      setSystem(system, true);
      scrollTo({ top: 0, behavior: reduced ? 'auto' : 'smooth' });
    };
    card.addEventListener('click', pick);
    card.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); pick(); } });
  });
  const tests = { all: () => true, sb: s => s.sb, second: s => s.second, replace: s => s.replace };
  filters.forEach(btn => btn.addEventListener('click', () => {
    filters.forEach(b => b.setAttribute('aria-pressed', b === btn));
    cards.forEach(card => {
      const on = tests[btn.dataset.f](SYSTEMS.find(s => s.id === card.dataset.id));
      card.classList.toggle('off', !on);
      card.toggleAttribute('data-perch-off', !on);
    });
  }));

  // --- Type ERASE ---------------------------------------------------------------------------
  const erase = $('#erase-input'), eraseBtn = $('#erase-go'), eraseBar = $('#erase-bar');
  erase.addEventListener('input', () => {
    const ok = erase.value.trim() === 'ERASE';
    eraseBtn.disabled = !ok;
    if (!ok) eraseBar.classList.remove('wiped');
  });
  eraseBtn.addEventListener('click', () => {
    eraseBar.classList.add('wiped');
    if (window.Frog) Frog.hop({ height: 90 });
  });

  // --- Film ---------------------------------------------------------------------------------
  const film = $('#film'), filmBtn = $('#film-play');
  filmBtn.addEventListener('click', () => {
    film.setAttribute('controls', '');
    filmBtn.hidden = true;
    film.play();
  });

  // --- FAQ: only one open at a time ---------------------------------------------------------
  const faqs = $$('.faq details');
  faqs.forEach(d => d.addEventListener('toggle', () => { if (d.open) faqs.forEach(o => { if (o !== d) o.open = false; }); }));

  // --- Footer: a press on the big word makes the frog jump ----------------------------------
  $('#big-word').addEventListener('click', () => window.Frog && Frog.hop({ height: 130, dur: 0.62, flip: 1 }));

  let ticking = false;
  const onScroll = () => {
    if (ticking) return;
    ticking = true;
    requestAnimationFrame(() => { paintStory(); ticking = false; });
  };
  addEventListener('scroll', onScroll, { passive: true });
  addEventListener('resize', onScroll);
  paintStory();
})();
