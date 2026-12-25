const $ = selector => document.querySelector(selector);
const icon = name => `<svg aria-hidden="true"><use href="#${name}"/></svg>`;
const home = $('#home');
const about = $('#about');
const detail = $('#detail');
const query = $('.find input');
const modal = $('dialog');
const menu = $('.menu');
const homeTitle = document.title;
let filter = 0;

// Pink Floyd covers stay local, so the public site offers only Ultimae.
// The switch appears where the local Pink Floyd captures exist.
const pinkFloyd = [...images].some(file => file.startsWith('scenes/pinkfloyd/'));
if (!pinkFloyd) $('.music').remove();
const musicButtons = document.querySelectorAll('[data-music]');
const preference = 'jl-demo-music';
let initial = 'ultimae';
try {
  if (pinkFloyd && localStorage.getItem(preference) === 'pinkfloyd') initial = 'pinkfloyd';
} catch { /* Storage is optional in private windows. */ }
let demo = collection(initial);
let catalog = demoCatalog(demo);
function markMusic() {
  for (const button of musicButtons) button.setAttribute('aria-pressed', button.dataset.music === demo.key);
}
markMusic();

function release(c, version = c.version) {
  return `${c.tag || c.id}-v${version}`;
}

// The package basename doubles as the component’s searchable identifier.
const stub = c => 'foo_jl_' + (c.asset || c.id);
const identifier = c => `<span class="stub">${stub(c)}</span>`;

// The static build crops the parts hidden by the cards. A plain checkout
// still works with the original screenshots and no generated thumbnails.
function catalogImage(file, priority = 'low') {
  const widths = typeof cardWidths !== 'undefined' && cardWidths[file];
  const sizes = '(max-width:620px) 83vw, (max-width:920px) 41vw, (max-width:1100px) 28vw, min(27vw, 365px)';
  const sources = widths ? widths.map(w => `previews/${w}/${file} ${w}w`).join(', ') : '';
  const src = sources ? `sizes="${sizes}" srcset="${sources}" src="previews/${widths[0]}/${file}"`
                      : `src="img/${file}"`;
  const eager = priority==='high' && (!location.hash || location.hash==='#components');
  return `<img alt="" loading="${eager ? 'eager' : 'lazy'}" decoding="async" fetchpriority="${priority}" ${src}>`;
}

function card(c, index) {
  const first = c.shots?.[0][0];
  const visual = first === null
    ? `<playback-preview kind="${c.id}" compact aria-hidden="true"></playback-preview>`
    : first ? catalogImage(first, index < 3 ? 'high' : 'auto')
    : `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${c.icon}"/></svg>`;
  return `<a class="card" href="#${c.id}">
    <div class="art ${c.id}">${visual}</div>
    <div class="blurb"><h3>${c.name}<span class="version">v${c.version}</span></h3>${identifier(c)}<p>${c.summary}</p></div>
  </a>`;
}

function row(c) {
  const shot = c.thumbnail || c.shots?.[0][0];
  return `<a class="row" href="#${c.id}">
    <div class="thumb ${c.id}" aria-hidden="true">
      <svg viewBox="0 0 24 24"><path d="${c.icon}"/></svg>
      ${shot ? `<template>${catalogImage(shot)}</template>` : ''}
    </div>
    <div><h3>${c.name}</h3>${identifier(c)}<p>${c.summary}</p></div>
    <span class="version">v${c.version}</span>${icon('arrow')}
  </a>`;
}

function hasCard(c) {
  return c.featured || (c.shots && !c.guideOnly);
}

// Native lazy loading may fetch several screens ahead. Only mount the
// small list thumbnails as the visitor approaches the list.
const thumbnails = new IntersectionObserver(entries => {
  for (const {target, isIntersecting} of entries) {
    if (!isIntersecting || !target.isConnected) continue;
    thumbnails.unobserve(target);
    const template = target.querySelector('template');
    template.replaceWith(template.content);
  }
}, {rootMargin:'320px 0px'});

function renderCatalog() {
  thumbnails.disconnect();
  const text = query.value.toLowerCase().trim();
  const matches = catalog.filter(c => (!filter || filter === c.category) &&
    [c.name, stub(c), c.summary, c.layout, c.id, c.lead, ...c.features.map(([title])=>title), categories[c.category]].join(' ').toLowerCase().includes(text));
  $('#count').textContent = matches.length;
  $('#status').textContent = `${matches.length} component${matches.length===1 ? '' : 's'} found`;
  $('#planned').hidden = !!filter || !!text;
  document.querySelectorAll('#filters button').forEach((el,i) => el.setAttribute('aria-pressed',i===filter));
  $('#results').innerHTML = matches.length
    ? `<div class="grid">${matches.filter(hasCard).map(card).join('')}</div>
       <div class="rows">${matches.filter(c=>!hasCard(c)).map(row).join('')}</div>`
    : '<div class="empty"><p>No components match this search.</p><button class="button">Clear filters</button></div>';
  for (const item of document.querySelectorAll('.thumb template')) thumbnails.observe(item.parentNode);
}

const shortLabels = ['All', 'Visualizers', 'Library', 'Audio'];
$('#filters').innerHTML = categories.map((name,i)=>`
  <button aria-label="${name}"><span>${name}</span><span>${shortLabels[i]}</span></button>
`).join('');
document.querySelectorAll('#filters button').forEach((el,i) => {
  el.onclick = () => { filter = i; renderCatalog(); };
});
query.oninput = renderCatalog;
$('#results').onclick = event => {
  if (event.target.closest('.empty button')) {
    filter = 0;
    query.value = '';
    renderCatalog();
    query.focus();
  }
};
$('#updates').innerHTML = updates.map(([id,note,version,date]) => {
  const c = catalog.find(item=>item.id===id);
  return `<a class="update" href="${github}/releases/tag/${release(c,version)}">
    <span>${date || c.date}</span><b>${c.name} <span class="version">v${version || c.version}</span></b>
    <p>${note}</p>${icon('external')}</a>`;
}).join('');

let albumColors = true;

function showShot(c, index) {
  const [file,label,description,tinted] = c.shots[index];
  const shell = file === 'shell-demo';
  $('#stage').innerHTML = shell ? '<shell-demo></shell-demo>' : file ? `
    ${tinted ? `<div class="color-toggle" role="group" aria-label="Album colors">
      <span>Album colors</span><button>On</button><button>Off</button>
    </div>` : ''}
    <button class="zoom" aria-label="Enlarge ${label} screenshot"><img alt="" fetchpriority="high"></button>`
    : `<playback-preview kind="${c.id}"></playback-preview>`;
  if (file && !shell) {
    $('#stage .zoom').onclick = preview;
    const image = $('#stage img');
    const alt = c.name + ' — ' + description;
    if (tinted) {
      const [on,off] = document.querySelectorAll('.color-toggle button');
      function setColors(enabled) {
        albumColors = enabled;
        on.setAttribute('aria-pressed', enabled);
        off.setAttribute('aria-pressed', !enabled);
        image.src = 'img/' + (enabled ? tinted : file);
        image.alt = alt + (enabled ? ' Album colors on.' : ' Album colors off.');
      }
      on.onclick = () => setColors(true);
      off.onclick = () => setColors(false);
      setColors(albumColors);
    } else {
      image.src = 'img/' + file;
      image.alt = alt;
    }
  }
  $('#caption').textContent = (c.sample ? 'Sample data · ' : '') + description;
  if (c.id==='waveform' && file===demo.key+'/bpm-phrase.webp') $('#caption').insertAdjacentHTML('beforeend',' <a href="#bpm">BPM Analyzer guide →</a>');
  if (shell) $('#caption').insertAdjacentHTML('beforeend',' <a href="#shell">JL Shell guide →</a>');
  document.querySelectorAll('.gallery .choices button').forEach((b,i)=>b.setAttribute('aria-pressed',index===i));
}

function preview(event) {
  const img = event.currentTarget.querySelector('img');
  $('dialog img').src = img.src;
  $('dialog img').alt = img.alt;
  modal.showModal();
}


function gallery(c) {
  if (!c.shots) return '';
  return `<figure class="gallery gallery-${c.id}">
    ${c.id==='effects_dsp'
      ? `<label class="effect-picker">Effect <select>${c.shots.map(([,label])=>`<option>${label}</option>`).join('')}</select></label>`
      : `<div class="choices" role="group" aria-label="Preview style">${c.shots.map(([,label])=>`<button>${label}</button>`).join('')}</div>`}
    <div id="stage"></div>
    <figcaption id="caption" aria-live="polite"></figcaption>
  </figure>`;
}

function spectrumHistory() {
  return `<section class="section"><h2>Release history</h2><div class="tline">${spectrumReleases.map(r => {
    const groups = r.g.map(([title,items])=>`<h4>${title}</h4><ul>${items.map(item=>`<li>${item}</li>`).join('')}</ul>`).join('');
    return `<div class="rel"><div>${r.v}<div class="dt">${r.d}</div></div>
      <details ${r.open?'open':''}><summary>Changes</summary>${r.p || ''}${groups}</details></div>`;
  }).join('')}</div></section>`;
}

function designSection() {
  return `<section class="section designs"><h2>Animated designs</h2>
    <p class="lead">Twenty designs draw the waveform, the cursor and the background as one picture, computed from the track itself. Choose a category in the component’s settings.</p>
    <div class="choices" role="group" aria-label="Design category">${waveDesigns.map(g=>`<button>${g.name} <span>${g.designs.length}</span></button>`).join('')}</div>
    <div id="designs"></div>
    <p class="note">Silent clips · ${musicSets.ultimae.track}</p>
  </section>`;
}

// A clip loads and plays only while its strip is in view.
const designClips = new IntersectionObserver(entries => {
  for (const {target,isIntersecting} of entries) {
    if (!isIntersecting) target.pause();
    else if (!reducedMotion.matches) target.play().catch(() => { /* The still stays. */ });
  }
}, {rootMargin:'80px'});
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

function showDesigns(index) {
  const group = waveDesigns[index];
  designClips.disconnect();
  detail.querySelectorAll('.designs .choices button').forEach((b,i)=>b.setAttribute('aria-pressed',index===i));
  $('#designs').innerHTML = `<p>${group.intro}</p>` + group.designs.map(([file,name,text]) => `<article>
    <video muted loop playsinline preload="none" width="1800" height="198" poster="img/waveform/${file}.webp" src="img/waveform/${file}.mp4" aria-label="${name} design"></video>
    <h3>${name}</h3><p>${text}</p></article>`).join('');
  detail.querySelectorAll('#designs video').forEach(v => {
    v.muted = true;
    designClips.observe(v);
  });
}

function renderDetail(c, selected = 0) {
  const download = `${github}/releases/download/${release(c)}/${stub(c)}.fb2k-component`;
  const notes = `${github}/releases/tag/${release(c)}`;
  const doc = c.doc === null ? notes : `${github}/blob/${release(c)}/${c.doc || 'docs/'+c.id+'.md'}`;
  const layout = c.layout && c.id !== 'shell'
    ? `<p>In <b>View › Layout › Edit Layout</b>, add <code>${c.layout}</code> on a new line where you want the panel and click <b>Apply</b>.</p>` : '';
  detail.classList.toggle('split',!!(c.shots && (c.sample || c.split || c.id==='plorg')));
  detail.innerHTML = `
    <a class="back" href="#components">${icon('arrow')} All components</a>
    <div class="guide-head">
    <div class="guide-name"><h1>${c.name}</h1>${identifier(c)}</div>
    <p class="lead">${c.lead || c.summary}</p>
    <div class="actions">
      <a class="button primary" href="${download}">${icon('download')} Download v${c.version}</a>
      <a class="button" href="${doc}">${c.doc===null?'Release notes':'Documentation'} ${icon('external')}</a>
    </div>
    ${c.id==='shell' ? '<shell-demo></shell-demo>' : gallery(c)}
    </div>
    ${c.id==='waveform' ? designSection() : ''}
    <section class="section"><h2>${c.id==='simplaylist'?'What’s new in 2.0':'Features'}</h2>
      <dl class="features">${c.features.map(([title,body])=>`<div><dt>${title}</dt><dd>${body}</dd></div>`).join('')}</dl>
    </section>
    <section class="section setup"><div><h2>Setup</h2><a href="#install">Installation guide ${icon('arrow')}</a></div>
      <div>${c.setup ? `<p>${c.setup}</p>`:''}${layout}
        ${c.layout && c.shots && !c.sample && !c.guideOnly ? `<p>Settings are in <b>Preferences › Display › ${c.name}</b>.</p>` : ''}
        <p><a href="${notes}">Release v${c.version} ${icon('external')}</a> · ${c.date}</p>
        ${c.credit ? '<p>With contributions from <a href="https://github.com/Scannou">@Scannou</a>.</p>':''}
      </div>
    </section>
    ${$('#'+c.id+'-reference')?.innerHTML || ''}
    ${c.id==='spectrum' ? spectrumHistory() : ''}
    <a class="back" href="#components">${icon('arrow')} All components</a>`;
  if (c.shots) {
    document.querySelectorAll('.gallery .choices button').forEach((el,i)=>el.onclick = () => showShot(c,i));
    const picker = $('.effect-picker select');
    if (picker) picker.onchange = () => showShot(c,picker.selectedIndex);
    if (picker) picker.selectedIndex = selected;
    showShot(c,selected);
  }
  designClips.disconnect();
  if (c.id==='waveform') {
    detail.querySelectorAll('.designs .choices button').forEach((el,i)=>el.onclick = () => showDesigns(i));
    showDesigns(0);
  }
}

function toggleMenu(open) {
  menu.setAttribute('aria-expanded',open);
  $('#links').classList.toggle('open',open);
}
menu.onclick = () => toggleMenu(menu.getAttribute('aria-expanded')!=='true');
$('header').addEventListener('click', e=>{ if(e.target.closest('a')) toggleMenu(false); });
modal.onclick = e => {
  if (e.target===modal || e.target.closest('dialog > button, dialog > img')) modal.close();
};
document.addEventListener('keydown', e => {
  if (e.key==='Escape') toggleMenu(false);
  if (e.key==='/' && !home.hidden && !e.metaKey && !e.ctrlKey && e.target!==query) {
    e.preventDefault();
    query.focus();
  }
});

// Preserve a visitor's place when they return from a guide using Back.
$('#results').addEventListener('click', event => {
  const link = event.target.closest('a');
  if (link && !event.metaKey && !event.ctrlKey && !event.shiftKey) {
    history.replaceState({ from: link.hash, y: window.scrollY }, '');
  }
});
function showAboutLayout() {
  const shot = demo.scenes + 'listening-room.webp';
  const image = about.querySelector('img');
  image.hidden = !images.has(shot);
  if (!image.hidden) image.src = 'img/' + shot;
  else image.removeAttribute('src');
}

function route() {
  const hash = location.hash.slice(1);
  const c = catalog.find(item=>item.id===hash);
  modal.close();
  detail.hidden = !c;
  about.hidden = hash !== 'about';
  home.hidden = !!c || !about.hidden;
  if (!home.hidden && !$('#results').hasChildNodes()) renderCatalog();
  const title = c ? c.name : about.querySelector('h1').textContent;
  document.title = home.hidden ? title+' — JL Components' : homeTitle;
  if (c) renderDetail(c);
  else detail.replaceChildren();
  if (!about.hidden) {
    showAboutLayout();
    about.focus({preventScroll:true});
  }
  if (!home.hidden && history.state?.from) {
    const link = document.querySelector('#results a[href="'+history.state.from+'"]');
    link?.focus({preventScroll:true});
    window.scrollTo(0,history.state.y);
    return;
  }
  if (c) detail.focus({preventScroll:true});
  if (['components','layout','news','install'].includes(hash)) document.getElementById(hash).scrollIntoView();
  else window.scrollTo(0,0);
}

// Match shots by basename so a missing optional file cannot shift the selection.
const shotKey = file => file?.split('/').pop() ?? 'playback';
for (const button of musicButtons) button.onclick = () => {
  const key = button.dataset.music;
  if (key === demo.key) return;
  const y = window.scrollY;
  const id = location.hash.slice(1);
  const old = catalog.find(c => c.id === id);
  const index = $('.effect-picker select')?.selectedIndex ??
    [...detail.querySelectorAll('.gallery .choices button')].findIndex(b => b.getAttribute('aria-pressed') === 'true');
  const current = old?.shots?.[index];
  const shell = detail.querySelector('shell-demo');
  const expanded = [...detail.querySelectorAll('details')].map(d => d.open);

  demo = collection(key);
  catalog = demoCatalog(demo);
  try { localStorage.setItem(preference, key); } catch { /* Session-only selection. */ }
  markMusic();
  if (home.hidden) $('#results').replaceChildren();
  else renderCatalog();
  const component = catalog.find(c => c.id === id);
  if (component) {
    const next = current && component.shots?.findIndex(([file]) => shotKey(file) === shotKey(current[0]));
    renderDetail(component, next >= 0 ? next : 0);
    detail.querySelectorAll('details').forEach((d,i) => d.open = !!expanded[i]);
    if (shell) detail.querySelector('shell-demo')?.restore(shell);
  }
  if (!about.hidden) showAboutLayout();
  document.dispatchEvent(new Event('musicchange'));
  window.scrollTo(0, y);
};

window.addEventListener('hashchange',route);
route();
