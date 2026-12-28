// Builds the site into dist/. The guides are Markdown in content/guides, and Troubleshooting, How hop
// works, Testing and the changelog come straight from the repository's own files, so they can't drift.
import { cpSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execSync } from 'node:child_process';
import { Marked } from 'marked';
import { systems, faqs } from './src/systems.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, '..');
const dist = join(here, 'dist');
const REPO = 'https://github.com/Arjun-Ingole/hop';
const read = p => readFileSync(join(here, p), 'utf8');
const readRepo = p => readFileSync(join(repoRoot, p), 'utf8');

const version = readRepo('Hop.csproj').match(/<Version>([^<]+)</)[1];

// The site must list exactly what the app offers.
const catalog = readRepo('engine/Catalog.ps1');
const appIds = [
  ...[...catalog.matchAll(/New-Entry '([\w-]+)'/g)].map(m => m[1]).filter(id => id !== 'custom'),
  ...[...catalog.matchAll(/New-UbuntuFlavor '([\w-]+)'/g)].map(m => m[1]),
  ...[...catalog.matchAll(/New-MintEdition '([\w-]+)'/g)].map(m => `mint-${m[1]}`),
].sort();
const siteIds = systems.map(s => s.id).sort();
if (appIds.join() !== siteIds.join()) throw new Error(`The site's systems don't match engine/Catalog.ps1.\napp:  ${appIds}\nsite: ${siteIds}`);

// And say what the app says about each: whether it's refused, can go on a second disk or replace Windows, and starts with
// Secure Boot on. Worked out as src/Engine.cs and MainForm.Choose.cs do, from the catalog's text. Anything this can't read
// stops the build, so a new kind of rule gets taught here instead of guessed at.
function catalogFlags(text) {
  // The same text with comments and what's inside strings blanked out, so braces and words in them don't count.
  let code = '';
  for (let i = 0, quote = null; i < text.length; i++) {
    const c = text[i];
    if (quote === '#') { if (c === '\n') { quote = null; code += c; } else code += ' '; continue; }
    if (quote === "'") {
      if (c === "'" && text[i + 1] === "'") { code += '  '; i++; continue; }
      if (c === "'") { quote = null; code += c; } else code += c === '\n' ? c : ' ';
      continue;
    }
    if (quote === '"') {
      if (c === '`' || (c === '"' && text[i + 1] === '"')) { code += '  '; i++; continue; }
      if (c === '"') { quote = null; code += c; } else code += c === '\n' ? c : ' ';
      continue;
    }
    if (c === '#' || c === "'" || c === '"') quote = c;
    code += c === '#' ? ' ' : c;
  }
  if (/@['"]|<#/.test(code)) throw new Error("engine/Catalog.ps1 has a here-string or block comment, which build.mjs can't read yet.");
  const fail = why => { throw new Error(`build.mjs can't read engine/Catalog.ps1: ${why}. Teach it, in catalogFlags.`); };

  // Where something ends: the first ; or line end, or the brace or bracket that closes what it's in.
  const end = from => {
    let depth = 0, i = from;
    for (; i < code.length; i++) {
      const c = code[i];
      if (c === '(' || c === '{') depth++;
      else if (c === ')' || c === '}') { if (--depth < 0) break; }
      else if (depth === 0 && (c === ';' || c === '\n')) break;
    }
    return i;
  };
  const closing = open => { let depth = 0; for (let i = open; i < code.length; i++) { if (code[i] === '{') depth++; else if (code[i] === '}' && --depth === 0) return i; } fail('a brace never closes'); };
  const body = name => {
    const at = code.search(new RegExp(`^function ${name}\\b`, 'm'));
    if (at < 0) fail(`no function ${name}`);
    let i = at + `function ${name}`.length;
    while (code[i] === ' ') i++;
    // Past its parameters, which can have a default of @{}.
    if (code[i] === '(') { for (let depth = 0; ; i++) { if (code[i] === '(') depth++; else if (code[i] === ')' && --depth === 0) { i++; break; } } }
    const open = code.indexOf('{', i);
    return { from: open, to: closing(open) };
  };
  // name = value, at brace depth 1 of a stretch of code: the keys of the hashtable an entry passes, or a helper returns.
  const keys = (from, to) => {
    const found = [];
    let depth = 0, top = null;
    for (let i = from; i < to; i++) {
      const c = code[i];
      if (c === '{') { depth++; continue; }
      if (c === '}') { depth--; continue; }
      const m = /^(\w+)\s*=(?!=)/.exec(code.slice(i, i + 40));
      if (!m || !/[{;\s]/.test(code[i - 1])) continue;
      const at = i + m[0].length, value = text.slice(at, end(at)).trim();
      if (depth === 1) found.push(top = { key: m[1], value, inside: [] });
      else if (depth > 1 && top) top.inside.push({ key: m[1], value });
      i = at - 1;
    }
    return found;
  };
  const list = name => {
    const m = text.match(new RegExp(`^\\$${name} = @\\(([^)]*)\\)`, 'm'));
    if (!m) fail(`no list $${name}`);
    return [...m[1].matchAll(/'([\w-]+)'/g)].map(x => x[1]);
  };
  const FLAGS = ['Refused', 'Steps', 'SecondDisk', 'FullDisk', 'SecureBootOff', 'OwnIsoOnly'];

  // Get-UbiquityRoute refuses what isn't in its list, and gives the rest Steps.
  const route = body('Get-UbiquityRoute');
  const routeList = text.slice(route.from, route.to).match(/^\s*if \(\$Id -notin \$(\w+)\) \{ return @\{ Refused =/m)?.[1] ?? fail('Get-UbiquityRoute no longer reads as it did');

  const catalog = body('Get-Catalog');
  const starts = [...code.slice(catalog.from, catalog.to).matchAll(/^ {8}New-(Entry|UbuntuFlavor|MintEdition) '/gm)].map(m => catalog.from + m.index);
  const flags = {};
  starts.forEach((from, n) => {
    const to = starts[n + 1] ?? catalog.to;
    const [, kind, name] = text.slice(from, to).match(/^ *New-(\w+) '([\w-]+)'/);
    const id = kind === 'MintEdition' ? `mint-${name}` : name;
    const own = Object.fromEntries(keys(from, to).filter(k => FLAGS.includes(k.key)).map(k => [k.key, k]));

    // What the helpers it calls add, which only Get-UbiquityRoute may do, and New-MintEdition with its Steps.
    let ubiquity = false, helperSteps = false;
    const seen = new Set(), calls = [{ from, to }];
    while (calls.length) {
      const where = calls.pop();
      for (const m of code.slice(where.from, where.to).matchAll(/\b((?:Get|New)-[A-Z]\w+)/g)) {
        const helper = m[1];
        if (helper === 'New-Entry' || seen.has(helper) || !new RegExp(`^function ${helper}\\b`, 'm').test(code)) continue;
        seen.add(helper);
        if (helper === 'Get-UbiquityRoute') {
          const arg = text.slice(where.from, where.to).match(/Get-UbiquityRoute (?:'([\w-]+)'|"mint-\$Edition")/);
          if (!arg || (arg[1] ?? id) !== id || (!arg[1] && kind !== 'MintEdition')) fail(`${id} calls Get-UbiquityRoute for something else`);
          ubiquity = true;
          continue;
        }
        const b = body(helper);
        let sets = FLAGS.filter(f => new RegExp(`[{;\\s]${f}\\s*=(?!=)`).test(code.slice(b.from, b.to)));
        if (helper === 'New-MintEdition' && sets.includes('Steps')) { helperSteps = true; sets = sets.filter(f => f !== 'Steps'); }
        if (sets.length) fail(`${helper} sets ${sets.join(', ')}`);
        calls.push(b);
      }
    }

    let refused = false, steps = ubiquity || helperSteps;
    if (ubiquity) refused = !list(routeList).includes(id), steps = !refused;
    if (own.Refused) {
      const v = own.Refused.value, m = v.match(/^\$\(if \('([\w-]+)' -notin \$(\w+)\)/);
      if (m && m[1] === id) refused = !list(m[2]).includes(id);
      else if (v === '$null') refused = false;
      else if (/^['"]/.test(v)) refused = true;
      else fail(`${id}'s Refused is ${v}`);
    }
    if (own.Steps) steps = own.Steps.value !== '$null';
    const truth = k => { const v = own[k]?.value; if (v === undefined || v === '$false') return false; if (v === '$true') return true; fail(`${id}'s ${k} is ${v}`); };
    const ownIsoOnly = k => own[k]?.inside.some(x => x.key === 'OwnIsoOnly' && x.value === '$true') ?? false;
    const secondDisk = !!own.SecondDisk && own.SecondDisk.value !== '$null';
    const fullDisk = !!own.FullDisk && own.FullDisk.value !== '$null';
    flags[id] = {
      refused,
      // Engine.cs: WindowsDiskOnly is Steps without SecondDisk. hop's own download is the site's case, so OwnIsoOnly counts.
      second: !refused && !(steps && !secondDisk) && !ownIsoOnly('SecondDisk'),
      replace: fullDisk && !ownIsoOnly('FullDisk'),
      sb: !truth('SecureBootOff'),
    };
  });
  return flags;
}
const appFlags = catalogFlags(catalog);
const drift = systems.flatMap(s => ['refused', 'second', 'replace', 'sb'].filter(k => !!s[k] !== appFlags[s.id][k]).map(k => `${s.id}: ${k} is ${!!s[k]} on the site, ${appFlags[s.id][k]} in the app`));
if (drift.length) throw new Error(`The site says something different from engine/Catalog.ps1 about these, in src/systems.mjs:\n  ${drift.join('\n  ')}`);

// Used only until the page asks GitHub for live numbers, and whenever it can't.
function githubNumbers() {
  try {
    const run = q => execSync(`gh api ${q}`, { stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
    return { stars: (+run(`repos/Arjun-Ingole/hop --jq .stargazers_count`)).toLocaleString('en-US') };
  } catch { return { stars: '1,000+' }; }
}

const slug = s => s.toLowerCase().replace(/<[^>]+>/g, '').replace(/&[a-z#0-9]+;/g, '').replace(/[^\w\s-]/g, '').trim().replace(/\s+/g, '-');
const strip = html => html.replace(/<[^>]+>/g, ' ').replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/\s+/g, ' ').trim();

// Links between the repository's own docs become links between pages here.
const docLinks = { 'TROUBLESHOOTING.md': 'troubleshooting', 'docs/TROUBLESHOOTING.md': 'troubleshooting', 'ARCHITECTURE.md': 'how-hop-works', 'docs/ARCHITECTURE.md': 'how-hop-works', 'TESTING.md': 'testing', 'docs/TESTING.md': 'testing', '../CHANGELOG.md': 'changelog', 'CHANGELOG.md': 'changelog' };

function render(markdown, root) {
  const heads = [];
  const marked = new Marked({
    renderer: {
      heading({ tokens, depth }) {
        const inner = this.parser.parseInline(tokens), id = slug(inner);
        if (depth === 2) heads.push({ id, title: strip(inner) });
        return `<h${depth} id="${id}"><a href="#${id}">${inner}</a></h${depth}>\n`;
      },
      link({ href, tokens }) {
        const inner = this.parser.parseInline(tokens);
        const [path, hash] = href.split('#');
        if (docLinks[path]) return `<a href="${root}guides/${docLinks[path]}/${hash ? `#${hash}` : ''}">${inner}</a>`;
        if (/^https?:|^#|^mailto:/.test(href)) return `<a href="${href}">${inner}</a>`;
        if (href.startsWith('guides/')) return `<a href="${root}${href}">${inner}</a>`;
        return `<a href="${REPO}/blob/main/${href.replace(/^\.\.\//, '')}">${inner}</a>`;
      },
      table(token) {
        const cell = c => this.parser.parseInline(c.tokens);
        const head = token.header.map(c => `<th>${cell(c)}</th>`).join('');
        const rows = token.rows.map(r => `<tr>${r.map(c => `<td>${cell(c)}</td>`).join('')}</tr>`).join('');
        return `<div class="table"><table>${head.replace(/<th><\/th>/g, '') ? `<thead><tr>${head}</tr></thead>` : ''}<tbody>${rows}</tbody></table></div>`;
      },
    },
  });
  const html = marked.parse(markdown);
  return { html, heads };
}

function frontMatter(text) {
  const m = text.match(/^---\n([\s\S]*?)\n---\n/);
  const meta = Object.fromEntries(m[1].split('\n').map(l => { const i = l.indexOf(':'); return [l.slice(0, i).trim(), l.slice(i + 1).trim()]; }));
  return { meta, body: text.slice(m[0].length) };
}

const guides = readdirSync(join(here, 'content/guides')).filter(f => f.endsWith('.md')).map(f => {
  const { meta, body } = frontMatter(read(`content/guides/${f}`));
  return { slug: f.replace('.md', ''), ...meta, order: +meta.order, body };
});
guides.push(
  { slug: 'faq', title: 'Questions', summary: 'What people ask most.', group: 'Start here', order: 5, body: faqs.map(([q, a]) => `## ${q}\n\n${a}\n`).join('\n') },
  { slug: 'troubleshooting', title: 'Every known problem', summary: 'The full list, with the technical details.', group: 'Under the hood', order: 0, body: readRepo('docs/TROUBLESHOOTING.md').replace(/^# .*\n/, '') },
  { slug: 'how-hop-works', title: 'How hop works', summary: 'The design, partition by partition.', group: 'Under the hood', order: 1, body: readRepo('docs/ARCHITECTURE.md').replace(/^# .*\n/, ''), wide: true },
  { slug: 'testing', title: "What's been tested", summary: 'What has run, system by system.', group: 'Under the hood', order: 2, body: readRepo('docs/TESTING.md').replace(/^# .*\n/, ''), wide: true },
  { slug: 'changelog', title: 'Changelog', summary: 'Changes by release.', group: 'Under the hood', order: 3, body: readRepo('CHANGELOG.md').replace(/^# .*\n/, ''), wide: true },
);
const GROUPS = ['Start here', 'During the install', 'Stuck', 'Afterwards', 'Under the hood'];
const external = [
  { title: 'Contributing', summary: 'Build it, or add a Linux system.', href: `${REPO}/blob/main/CONTRIBUTING.md` },
  { title: 'Security', summary: 'How to report a vulnerability.', href: `${REPO}/blob/main/SECURITY.md` },
];
const byOrder = (a, b) => a.order - b.order;
const inGroup = g => guides.filter(x => x.group === g).sort(byOrder);

// --- What's new: the newest release in CHANGELOG.md, its bold lines as cards ---------------------
function latestRelease() {
  const text = readRepo('CHANGELOG.md');
  const m = text.match(/^## (\d[\w.]*) - (\d{4}-\d{2}-\d{2})\n([\s\S]*?)(?=^## |$(?![\s\S]))/m);
  if (!m) throw new Error("CHANGELOG.md has no release like '## 0.3.5 - 2026-11-28'.");
  const [, ver, date, body] = m;
  const items = [];
  let kind = '';
  for (const line of body.split('\n')) {
    const h = line.match(/^### (\w+)/);
    if (h) { kind = h[1]; continue; }
    const b = line.match(/^- \*\*(.+?)\*\*\s*(.*)/);
    if (!b) continue;
    const title = b[1].replace(/\s*\(issue #\d+\)/, '').replace(/[.:]$/, '');
    let rest = b[2].replace(/^\(issue #\d+\)\.?\s*/, '');
    rest = (rest.match(/^.*?[.!?](?=\s|$)/) || [rest])[0];
    items.push({ kind, title, text: rest });
  }
  if (!items.length) throw new Error(`CHANGELOG.md's ${ver} has no bold lines for the site's What's new.`);
  const nice = new Date(date + 'T12:00:00Z').toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });
  return { ver, date: nice, items };
}
const release = latestRelease();
if (release.ver !== version) console.warn(`Note: CHANGELOG.md's newest release is ${release.ver}, but Hop.csproj says ${version}.`);
const inline = t => new Marked().parseInline(t);
// content/whats-new.md says the same in plain words. It's used only while it's about the newest release,
// so a release without one falls back on CHANGELOG.md's own bold lines, and the build says so.
let plain = null;
{
  const { meta, body } = frontMatter(read('content/whats-new.md'));
  if (meta.version === release.ver) {
    plain = { headline: meta.headline, items: [...body.matchAll(/^- (New|Changed|Fixed): \*\*(.+?)\*\*\s*(.*)$/gm)].map(m => ({ kind: m[1], title: m[2].replace(/\.$/, ''), text: m[3] })) };
  } else console.warn(`Note: site/content/whats-new.md is about ${meta.version}, not ${release.ver}. The home page uses CHANGELOG.md's wording until it's updated.`);
}
const newsItems = plain ? plain.items : release.items.map(x => ({ ...x, kind: x.kind === 'Added' ? 'New' : x.kind }));
const whatsNew = newsItems.slice(0, 6).map(x => `<li class="rise"><span class="tag ${x.kind.toLowerCase()}">${x.kind}</span><b>${inline(x.title)}</b>${x.text ? `<p>${inline(x.text)}</p>` : ''}</li>`).join('');
const newHeadline = plain ? plain.headline : strip(inline(release.items[0].title));

const numbers = githubNumbers();
const shared = {
  version, repo: REPO, download: `${REPO}/releases/latest/download/hop.exe`, count: systems.length, disk: 476,
  replaceCount: systems.filter(s => s.replace).length, ...numbers,
  newHeadline, newDate: release.date,
};
const fill = (template, values) => template.replace(/\{\{(\w+)\}\}/g, (all, key) => (key in values ? values[key] : all));

const shell = read('src/shell.html');
function page({ root, title, description, body, scripts = '', bodyClass = '', canonical = '' }) {
  return fill(shell, { ...shared, root, title, description, body: fill(body, { ...shared, root }), scripts, bodyClass, canonical });
}

function guideIndex(root) {
  return GROUPS.map(g => `<div><h3>${g}</h3><ul>${inGroup(g).map(x => `<li><a href="${root}guides/${x.slug}/"><b>${x.title}</b><span>${x.summary}</span></a></li>`).join('')}${g === 'Under the hood' ? external.map(x => `<li><a href="${x.href}"><b>${x.title}</b><span>${x.summary}</span></a></li>`).join('') : ''}</ul></div>`).join('');
}

// --- Search index ------------------------------------------------------------------------------
const search = [];
const rendered = new Map();
for (const g of guides) {
  const { html, heads } = render(g.body, '../../');
  rendered.set(g.slug, { html, heads });
  search.push({ title: g.title, page: g.group, href: `guides/${g.slug}/`, text: strip(html).slice(0, 400) });
  // Each section is its own result, so a search lands on the answer.
  const parts = html.split(/(?=<h2 id=")/);
  for (const part of parts) {
    const m = part.match(/^<h2 id="([^"]+)"><a [^>]+>([\s\S]*?)<\/a><\/h2>/);
    if (m) search.push({ title: strip(m[2]), page: g.title, href: `guides/${g.slug}/#${m[1]}`, text: strip(part.slice(m[0].length)).slice(0, 700) });
  }
}

// --- Write -------------------------------------------------------------------------------------
rmSync(dist, { recursive: true, force: true });
mkdirSync(dist, { recursive: true });
cpSync(join(here, 'public'), dist, { recursive: true });
mkdirSync(join(dist, 'logos'));
for (const f of readdirSync(join(repoRoot, 'assets/logos'))) if (f.endsWith('.svg')) cpSync(join(repoRoot, 'assets/logos', f), join(dist, 'logos', f));
mkdirSync(join(dist, 'brand'));
for (const f of ['hop-icon.svg', 'hop-icon-256.png', 'hop-mark.svg']) cpSync(join(repoRoot, 'assets/brand', f), join(dist, 'brand', f));
for (const f of ['site.css', 'frog.js', 'site.js', 'home.js']) cpSync(join(here, 'src', f), join(dist, f));
writeFileSync(join(dist, 'search.js'), `window.HOP_SEARCH=${JSON.stringify(search)};`);
writeFileSync(join(dist, '.nojekyll'), '');

// Home
// A refused system is still listed, as the app lists it, but says it can't be picked yet.
const notYet = s => s.refused ? `<small style="display:block;color:var(--gray);font-size:13px">${s.replace ? 'Only to replace Windows' : 'Not offered yet'}</small>` : '';
const systemCards = systems.map(s => `<div class="sys rise" role="button" tabindex="0" aria-label="Try ${s.name} at the top" data-id="${s.id}" data-hop data-catch data-perch=".86" data-perch-still data-perch-size="34" data-perch-drop=".62"><img src="{{root}}logos/${s.logo}.svg" alt="" loading="lazy" width="36" height="36"><span><b>${s.name}</b>${notYet(s)}</span></div>`).join('');
const faqItems = faqs.slice(0, 6).map(([q, a], i) => `<details${i === 0 ? ' open' : ''}><summary>${q}<i aria-hidden="true"></i></summary><div><p>${a}</p></div></details>`).join('');
const homeBody = fill(read('src/home.html'), { systemCards, faqItems, whatsNew, guideIndex: guideIndex('{{root}}') });
// The Secure Boot filter shows what can be installed with it on, which a refused system can't, unless it can replace Windows.
const clientSystems = JSON.stringify(systems.map(({ id, name, note, color, logo, source, second, replace, sb, refused }) => ({ id, name, note, color, logo, source, second, replace, sb: sb && (replace || !refused), refused })));
writeFileSync(join(dist, 'index.html'), page({
  root: './', title: 'hop: install Linux next to Windows without a USB stick',
  description: 'hop is a free Windows app that installs Linux next to Windows without a USB stick. Pick a system, drag to choose its space, click Install.',
  body: homeBody, bodyClass: 'home', canonical: '',
  scripts: `<script>window.HOP_SYSTEMS=${clientSystems};window.HOP_ROOT='./';</script><script src="./home.js" defer></script>`,
}));

// Guides
const guideNav = (root, active) => GROUPS.map(g => `<div><h4>${g}</h4>${inGroup(g).map(x => `<a href="${root}guides/${x.slug}/"${x.slug === active ? ' class="on" aria-current="page"' : ''}>${x.title}</a>`).join('')}</div>`).join('');
const searchBox = `<div class="search" data-search><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M16.500 16.500 21 21"/></svg><input type="search" placeholder="Search the docs" aria-label="Search the docs"><ul hidden></ul></div>`;

mkdirSync(join(dist, 'guides'));
writeFileSync(join(dist, 'guides/index.html'), page({
  root: '../', title: 'Docs | hop', description: 'Everything about hop, in plain words: installing Linux next to Windows, step by step, and what to do if something goes wrong.', bodyClass: 'guides-home',
  body: `<section class="guides-hero"><div class="wrap"><h1 class="display" data-perch=".12" data-perch-still>Docs</h1><p class="sub">Everything about hop, in plain words. New here? Start with <a href="../guides/first-install/">Your first install</a>.</p><div class="search big" data-search data-perch=".9" data-perch-still><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M16.500 16.500 21 21"/></svg><input type="search" placeholder="Search the docs" aria-label="Search the docs"><ul hidden></ul></div><div class="paths">${[
    ['first-install', 'I want to install Linux', 'Start to finish, in seven short steps.', '#22b14c'],
    ['fix-a-problem', 'Something went wrong', 'The usual snags, each with a one-line fix.', '#f5a524'],
    ['screens', 'What is hop showing me?', 'Every screen, explained.', '#3689E6'],
  ].filter(([slug]) => guides.some(x => x.slug === slug)).map(([slug, t, d, c]) => `<a class="path" style="--c:${c}" href="${slug}/" data-hop data-perch=".85" data-perch-still><b>${t}</b><span>${d}</span><i aria-hidden="true">→</i></a>`).join('')}</div><div class="guide-index">${guideIndex('../')}</div></div></section>`,
  scripts: '',
}));

for (const g of guides) {
  const { html, heads } = rendered.get(g.slug);
  const flat = GROUPS.flatMap(inGroup), i = flat.indexOf(g), prev = flat[i - 1], next = flat[i + 1];
  mkdirSync(join(dist, 'guides', g.slug));
  const toc = heads.length > 1 ? `<nav class="toc" aria-label="On this page"><h4>On this page</h4>${heads.map(h => `<a href="#${h.id}" data-perch="0" data-perch-size="22" data-perch-bottom data-perch-still data-perch-off>${h.title}</a>`).join('')}</nav>` : '';
  writeFileSync(join(dist, 'guides', g.slug, 'index.html'), page({
    root: '../../', title: `${g.title} | hop`, description: g.summary, bodyClass: `guide${g.wide ? ' wide' : ''}`,
    body: `<div class="wrap guide-layout">
  <aside class="guide-nav"><a class="back" href="../">All docs</a>${searchBox}${guideNav('../../', g.slug)}</aside>
  <article class="prose">
    <h1 data-perch=".92" data-perch-still>${g.title}</h1>
    <p class="summary">${g.summary}</p>
    <p class="meta">${Math.max(1, Math.round(strip(html).split(' ').length / 200))} min read</p>
    ${html}
    <p class="still-stuck">Still stuck? <a href="../get-help/">Ask for help</a>.</p>
    <nav class="pager">${prev ? `<a href="../${prev.slug}/"><small>Previous</small><b>${prev.title}</b></a>` : '<span></span>'}${next ? `<a class="next" href="../${next.slug}/"><small>Next</small><b>${next.title}</b></a>` : ''}</nav>
  </article>
  ${toc}
</div>`,
    scripts: '',
  }));
}

writeFileSync(join(dist, '404.html'), page({
  root: '/hop/', title: 'Not found | hop', description: 'That page does not exist.', bodyClass: 'lost',
  body: `<section class="guides-hero"><div class="wrap"><h1 class="display" data-perch=".12" data-perch-still>Page not found</h1><p class="cta-row"><a class="btn big" href="/hop/">Back to hop</a><a class="btn ghost big" href="/hop/guides/">Guides</a></p></div></section>`,
}));

console.log(`Built ${guides.length} guides and ${search.length} search entries, for hop ${version}.`);
