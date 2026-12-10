// On every page: live numbers, search over the guides, and the frog following along an article.
(() => {
  const format = n => n.toLocaleString('en-US');

  // Numbers come from GitHub, and whatever was built into the page stays if that fails.
  fetch('https://api.github.com/repos/Arjun-Ingole/hop').then(r => r.ok ? r.json() : null).then(repo => {
    if (!repo) return;
    document.querySelectorAll('[data-stars]').forEach(el => { el.textContent = format(repo.stargazers_count); });
  }).catch(() => {});
  // Search: every section of every guide, by its words. An exact title match comes first.
  document.querySelectorAll('[data-search]').forEach(box => {
    const input = box.querySelector('input'), list = box.querySelector('ul');
    const escape = s => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
    let active = -1;
    function render() {
      const words = input.value.toLowerCase().split(/\s+/).filter(w => w.length > 1);
      active = -1;
      if (!words.length) { list.hidden = true; list.innerHTML = ''; return; }
      const found = (window.HOP_SEARCH || []).map(item => {
        const title = item.title.toLowerCase(), text = item.text.toLowerCase();
        let score = 0;
        for (const w of words) {
          if (title.includes(w)) score += 6;
          else if (text.includes(w)) score += 1;
          else return null;
        }
        if (title === input.value.trim().toLowerCase()) score += 20;
        return { item, score };
      }).filter(Boolean).sort((a, b) => b.score - a.score).slice(0, 7);
      list.hidden = false;
      list.innerHTML = found.length
        ? found.map(({ item }) => {
            const at = item.text.toLowerCase().indexOf(words[0]);
            const clip = at < 0 ? item.text.slice(0, 110) : item.text.slice(Math.max(0, at - 36), at + 84);
            return `<li><a href="${window.HOP_ROOT}${item.href}"><b>${escape(item.title)}</b><span>${escape(item.page)}</span><small>${escape(clip)}…</small></a></li>`;
          }).join('')
        : `<li class="none">Nothing for that yet. <a href="https://github.com/Arjun-Ingole/hop/issues/new">Ask on GitHub</a> and paste hop's bug report.</li>`;
    }
    input.addEventListener('input', render);
    input.addEventListener('focus', render);
    input.addEventListener('keydown', e => {
      const links = [...list.querySelectorAll('a')];
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        if (!links.length) return;
        active = (active + (e.key === 'ArrowDown' ? 1 : -1) + links.length) % links.length;
        links.forEach((a, i) => a.classList.toggle('active', i === active));
      }
      if (e.key === 'Enter' && links.length) location.href = links[Math.max(active, 0)].href;
      if (e.key === 'Escape') { input.value = ''; render(); }
    });
    document.addEventListener('pointerdown', e => { if (!box.contains(e.target)) list.hidden = true; });
  });

  // The menu on narrow screens.
  const menuBtn = document.querySelector('.menu-btn'), menu = document.getElementById('menu');
  if (menuBtn && menu) {
    const setMenu = open => { menu.hidden = !open; menuBtn.setAttribute('aria-expanded', open); document.body.classList.toggle('menu-open', open); };
    menuBtn.addEventListener('click', () => setMenu(menu.hidden));
    menu.addEventListener('click', e => { if (e.target.closest('a')) setMenu(false); });
    addEventListener('keydown', e => { if (e.key === 'Escape' && !menu.hidden) { setMenu(false); menuBtn.focus(); } });
    matchMedia('(min-width: 861px)').addEventListener('change', e => { if (e.matches) setMenu(false); });
  }

  // "/" or Cmd/Ctrl+K opens search from anywhere.
  const palette = document.getElementById('palette');
  if (palette) {
    const input = palette.querySelector('input');
    const open = () => { palette.hidden = false; document.body.classList.add('palette-open'); input.value = ''; input.dispatchEvent(new Event('input')); requestAnimationFrame(() => input.focus()); };
    const close = () => { palette.hidden = true; document.body.classList.remove('palette-open'); };
    document.querySelectorAll('[data-open-search]').forEach(b => b.addEventListener('click', open));
    addEventListener('keydown', e => {
      const typing = /^(INPUT|TEXTAREA|SELECT)$/.test(document.activeElement?.tagName) || document.activeElement?.isContentEditable;
      if ((e.key === 'k' && (e.metaKey || e.ctrlKey)) || (e.key === '/' && !typing)) { e.preventDefault(); palette.hidden ? open() : close(); }
      else if (e.key === 'Escape' && !palette.hidden) close();
    });
    palette.addEventListener('pointerdown', e => { if (e.target === palette) close(); });
  }

  // In a guide, the frog sits on the heading you're reading in the side list.
  const toc = [...document.querySelectorAll('.toc a')];
  if (toc.length) {
    const heads = toc.map(a => document.getElementById(decodeURIComponent(a.hash.slice(1))));
    let current = null;
    const update = () => {
      let at = 0;
      heads.forEach((h, i) => { if (h && h.getBoundingClientRect().top < innerHeight * 0.3) at = i; });
      if (toc[at] === current) return;
      current = toc[at];
      toc.forEach(a => a.classList.toggle('on', a === current));
      if (window.Frog && innerWidth > 1180) Frog.pin(current);
    };
    addEventListener('scroll', update, { passive: true });
    update();
  }
})();
