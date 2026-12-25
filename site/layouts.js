(() => {
  // Keep the text selectable when clipboard permissions are unavailable.
  function copyControl(root) {
    const buttons = root.querySelectorAll('.copy');
    const field = root.querySelector('textarea');
    let timer;
    function resetLabels() {
      clearTimeout(timer);
      for (const button of buttons) button.querySelector('span').textContent = 'Copy layout';
    }
    async function copy(event) {
      const label = event.currentTarget.querySelector('span');
      const text = field.value;
      resetLabels();
      try {
        await navigator.clipboard.writeText(text);
        if (field.value !== text) return;
        label.textContent = 'Copied ✓';
        timer = setTimeout(resetLabels, 2200);
      } catch {
        if (field.value !== text) return;
        field.closest('details').open = true;
        field.focus();
        field.select();
        label.textContent = 'Press ⌘C';
      }
    }
    for (const button of buttons) button.onclick = copy;
    return (text, unavailable = false) => {
      resetLabels();
      field.value = text;
      field.rows = Math.max(3, text.trim().split('\n').length);
      field.hidden = !text;
      for (const button of buttons) {
        button.disabled = !text;
        if (unavailable) button.querySelector('span').textContent = 'Copy unavailable';
      }
    };
  }

  const presets = {
    'listening-room': {
      description: 'Browse playlist folders, play an album in SimPlaylist and follow your Last.fm history alongside four visualizers.',
      plugins: ['plorg','simplaylist','scrobble','playback-controls','waveform','spectrum','vectorscope','levelmeter'],
      appearance: 'Give SimPlaylist just over half the width. Leave a slim strip for the waveform and the bottom quarter for the visualizers. In SimPlaylist 2.0.1, choose Inset for Album spacing and enable Album colors. Choose analog VU meters in Level Meter.'
    },
    'album-focus': {
      description: 'A wall of album covers with the waveform above and playback controls below.',
      plugins: ['simplaylist','waveform','playback-controls'],
      appearance: 'The layout opens SimPlaylist in Grid view. Drag the dividers to leave most of the window for covers, then choose a tile size that fits your screen.'
    },
    'three-columns': {
      description: 'A JL Shell–inspired layout built with standard splitters. <a href="#shell">Try the interactive JL Shell demo →</a>',
      plugins: ['plorg','simplaylist','scrobble','spectrum','vectorscope','playback-controls','waveform'],
      appearance: 'Drag the dividers to leave narrow columns for your playlists and Last.fm history. Give the middle column to SimPlaylist and its two visualizers. In SimPlaylist 2.0.1, choose Inset for Album spacing and enable Album colors.'
    }
  };
  const gallery = document.querySelector('#layout');
  const buttons = gallery.querySelectorAll('[data-layout]');
  const setText = copyControl(gallery);
  const links = ids => ids.map(id => '<a href="#'+id+'">'+catalog.find(c=>c.id===id).name+'</a>').join(', ');
  const slot = gallery.querySelector('.layout-slot');
  const dialog = document.querySelector('dialog');

  // Use the same player in the large view so its clock and transport survive zoom.
  function expandLayout() {
    if (dialog.open) {
      dialog.close();
      return;
    }
    const player = slot.firstElementChild;
    const toggle = player.querySelector('.layout-preview');
    slot.style.height = slot.offsetHeight+'px';
    dialog.classList.add('layout-dialog');
    dialog.setAttribute('aria-label','Live layout preview');
    toggle.setAttribute('aria-label','Shrink the foobar2000 layout');
    dialog.append(player);
    dialog.onclose = () => {
      slot.prepend(player);
      slot.style.height = '';
      dialog.classList.remove('layout-dialog');
      dialog.setAttribute('aria-label','Image preview');
      toggle.setAttribute('aria-label','Enlarge the foobar2000 layout');
      if (!gallery.closest('[hidden]')) toggle.focus({preventScroll:true});
      dialog.onclose = null;
    };
    dialog.showModal();
  }

  // Optional native captures are absent from public builds. Use the same
  // selected-set track data for the gallery and the JL Shell panels.
  function sleeve(index) {
    // Match the first albums across the playlist, grid and sample history.
    return `data-sleeve="${index%3}" style="--hue:${(178+index*79)%360}"`;
  }

  function samplePlaylist() {
    return `<span class="sample-list">
      <span class="sample-head"><span>#</span><span>Title</span><span>Artist</span><span>Duration</span></span>
      ${demo.albums.map(({title,artist,tracks},index) => `
        <span class="sample-album" ${sleeve(index)}>
          <i class="record"></i>
          <strong>${title}</strong>
          ${tracks.map(([track,duration],i) => `
            <span class="sample-track ${track===demo.trackTitle ? 'current' : ''}">
              <span>${String(i+1).padStart(2,'0')}</span><span>${track}</span><span>${artist}</span><span>${duration}</span>
            </span>`).join('')}
        </span>`).join('')}
    </span>`;
  }

  function sampleHistory() {
    return `<span class="sample-history">
      <strong>Last.fm · Recent tracks</strong>
      ${demo.history.map(([title,artist],i) => `
        <span class="sample-scrobble" ${sleeve(i)}>
          <i class="record"></i><span><b>${title}</b>${artist}</span>
          <small>${i===0 ? 'Now playing' : i*7<60 ? i*7+'m ago' : '1h ago'}</small>
        </span>`).join('')}
    </span>`;
  }

  function sampleLayout(id) {
    if (id==='album-focus') {
      const titles = [...demo.albums.map(a=>a.title), ...demo.gridTitles];
      return `<span class="sample-grid">${titles.map((title,i) =>
        `<span ${sleeve(i)}><i class="record"></i>${title}</span>`).join('')}</span>`;
    }
    const sidebar = demo.key+'/plorg.webp';
    return `<span class="sample-columns">
      ${images.has(sidebar) ? `<img alt="" src="img/${sidebar}">` : `<span class="shell-fallback">${demo.fallback.sidebar}</span>`}
      ${samplePlaylist()}${sampleHistory()}
    </span>`;
  }

  function showLayout(id, name) {
    const kinds = id==='album-focus' ? [] : ['spectrum','vectorscope'];
    if (id==='listening-room') kinds.push('levelmeter');
    const image = demo.scenes+id+'.webp';
    const available = images.has(image);
    slot.innerHTML = `
      <div class="layout-player ${id}">
        <button class="layout-preview" aria-label="Enlarge the foobar2000 layout">
          ${available ? `<img loading="lazy" src="img/${image}" alt="foobar2000 with the ${name} layout and ${demo.name} albums">` : sampleLayout(id)}
        </button>
        <playback-preview kind="waveform"></playback-preview>
        ${kinds.length ? `<div class="layout-vis">${kinds.map(kind=>
          `<playback-preview compact kind="${kind}" aria-label="${catalog.find(c=>c.id===kind).name}"></playback-preview>`
        ).join('')}</div>` : ''}
      </div>`;
    slot.querySelector('.layout-preview').onclick = expandLayout;
    gallery.querySelector('figcaption').textContent =
      (available ? 'Silent preview' : 'Illustrated preview · No audio') + ' · Drag the waveform to seek.' +
      (id==='album-focus' ? '' : ' Last.fm shows sample listening history.');
  }

  let selected;
  async function selectLayout(button) {
    const id = selected = button.dataset.layout;
    const preset = presets[id];
    for (const b of buttons) b.setAttribute('aria-pressed', b===button);
    const get = selector => gallery.querySelector(selector);
    get('.description').innerHTML = preset.description;
    get('.requires').innerHTML = 'Required components · '+links(preset.plugins)+'.';
    get('.appearance').textContent = preset.appearance;
    get('.preset-name').textContent = button.textContent;
    showLayout(id,button.textContent);
    const file = id+'.txt';
    get('[download]').href = file;
    setText('');
    try {
      const response = await fetch(file);
      if (!response.ok) throw Error();
      const text = await response.text();
      if (selected===id) setText(text);
    } catch {
      if (selected===id) setText('',true);
    }
  }
  buttons.forEach(button => button.onclick = () => selectLayout(button));
  selectLayout(buttons[0]);
  document.addEventListener('musicchange', () => {
    showLayout(selected, gallery.querySelector('.preset-name').textContent);
  });

  function panel(name, alt, hidden = false) {
    const file = demo.scenes+'shell-'+name+'.webp';
    const fallback = demo.fallback;
    const hide = hidden ? ' hidden' : '';
    if (images.has(file)) return `<img src="img/${file}" alt="${alt}"${hidden ? ' loading="lazy"' : ''}${hide}>`;
    if (name==='playlist') return samplePlaylist();
    if (name==='inspector') return sampleHistory();
    return `<div class="shell-fallback"${hide}>${fallback[name] || fallback.biography}</div>`;
  }

  function side(name,title,top,drawer,label) {
    return `
      <div class="shell-${name} shell-side">
        <div class="shell-top">
          <div class="side-head">
            ${title}
            <button type="button" class="drawer" aria-expanded="true" aria-label="${label} drawer" title="Toggle ${label}">
              <svg viewBox="0 0 24 24"><rect x="2" y="4" width="20" height="16" rx="3"/><path d="M2 14h20"/></svg>
            </button>
          </div>
          <div class="side-scroll">${panel(top,title)}</div>
        </div>
        <div class="shell-bottom">${panel(drawer,label)}</div>
      </div>`;
  }

  class ShellDemo extends HTMLElement {
    restore(previous) {
      for (const selector of ['[data-panel]', '.drawer', '.shell-pages button:not(.fold)']) {
        const old = previous.querySelectorAll(selector);
        this.querySelectorAll(selector).forEach((button,i) => {
          const attr = button.matches('.drawer') ? 'aria-expanded' : 'aria-pressed';
          if (button.getAttribute(attr) !== old[i].getAttribute(attr)) button.click();
        });
      }
      const mode = this.querySelector('select');
      mode.value = previous.querySelector('select').value;
      mode.onchange();
    }

    connectedCallback() {
      this.innerHTML = `
        <div class="shell-tools" role="group" aria-label="Configure JL Shell">
          <button data-panel="sidebar" aria-pressed="true"><svg viewBox="0 0 24 24"><rect x="2" y="4" width="20" height="16" rx="3"/><path d="M9 4v16"/></svg>Sidebar</button>
          <button data-panel="inspector" aria-pressed="true"><svg viewBox="0 0 24 24"><rect x="2" y="4" width="20" height="16" rx="3"/><path d="M15 4v16"/></svg>Inspector</button>
          <select aria-label="Visualization pane">
            <option value="pair">Spectrum + Vectorscope</option>
            <option value="map">Spectrogram</option>
            <option value="off">Hide visualizers</option>
          </select>
        </div>
        <div class="shell-frame">
          <div class="shell-body">
            ${side('sidebar','Playlists','sidebar','queue','Queue')}
            <div class="shell-main">
              <div class="shell-pages">
                <button aria-pressed="true">Playlist</button>
                <button aria-pressed="false">Now Playing</button>
                <button class="fold" aria-pressed="true" aria-label="Visualizers" title="Toggle visualizers"><svg viewBox="0 0 24 24"><rect x="2" y="4" width="20" height="16" rx="3"/><path d="M2 14h20"/></svg></button>
              </div>
              <div class="shell-content">
                ${panel('playlist',`SimPlaylist playing ${demo.track}`)}
                ${panel('hero',`Now Playing · ${demo.track} from ${demo.album}`,true)}
              </div>
              <div class="shell-vis">
                <playback-preview compact kind="spectrum" aria-label="Spectrum"></playback-preview>
                <playback-preview compact kind="vectorscope" aria-label="Vectorscope"></playback-preview>
                <playback-preview compact kind="spectrogram" aria-label="Spectrogram" hidden></playback-preview>
              </div>
            </div>
            ${side('inspector','Biography','bio','inspector','Last.fm')}
          </div>
          <playback-preview kind="waveform"></playback-preview>
        </div>
        <div class="shell-note">Use the corner buttons to fold Queue, visualizers and Last.fm. Drag the waveform to seek. Silent preview with sample Last.fm history.</div>
        <details>
          <summary>Use this JL Shell layout</summary>
          <p>Install JL Shell and the panels listed below. In <b>Preferences › Display › JL Shell</b>, choose <b>From the layout line</b>.</p>
          <p class="requires"></p>
          <p>Save your current layout, then replace the text in <b>View › Layout › Edit Layout</b> with this line and click <b>Apply</b>. The line follows the sidebar and inspector switches. Use the corner buttons in JL Shell to open or close the drawers. Choose the active page and visualizers in the player.</p>
          <textarea readonly aria-label="JL Shell layout line" spellcheck="false"></textarea>
          <button type="button" class="button primary copy"><svg><use href="#copy"/></svg><span aria-live="polite">Copy layout</span></button>
        </details>`;
      const get = selector => this.querySelector(selector);
      const setLine = copyControl(this);
      const panels = this.querySelectorAll('[data-panel]');
      const mode = get('select');
      const fold = get('.fold');
      let lastMode = 'pair';
      const updateLayout = () => {
        const sidebar = !get('.shell-sidebar').hidden;
        const inspector = !get('.shell-inspector').hidden;
        const ids = ['simplaylist','albumart','playback-controls','waveform'];
        if (this.closest('#stage')) ids.unshift('shell');
        if (sidebar) ids.push('plorg','queuemanager');
        if (inspector) ids.push('biography','scrobble');
        if (mode.value==='map') ids.push('spectrogram');
        if (mode.value==='pair') ids.push('spectrum','vectorscope');
        get('.requires').innerHTML = links(ids);
        setLine('jl_shell sidebar='+(sidebar?'plorg':'none')+' pages=simplaylist,albumart_ext inspector='+
          (inspector?'biography':'none')+' sidebar_drawer='+(sidebar?'queue_manager':'none')+
          ' inspector_drawer='+(inspector?'lastfm_scrobbler':'none'));
      };
      panels.forEach(button => {
        const panel = get('.shell-'+button.dataset.panel);
        button.onclick = () => {
          panel.hidden = !panel.hidden;
          button.setAttribute('aria-pressed',!panel.hidden);
          updateLayout();
        };
      });
      this.querySelectorAll('.shell-side').forEach(side => {
        const drawer = side.querySelector('.drawer');
        const bottom = side.querySelector('.shell-bottom');
        drawer.onclick = () => {
          bottom.hidden = !bottom.hidden;
          drawer.setAttribute('aria-expanded',!bottom.hidden);
          const bio = side.querySelector('.shell-inspector .side-scroll');
          if (bio) bio.innerHTML = panel(bottom.hidden ? 'biography' : 'bio','Biography');
        };
      });
      const pages = this.querySelectorAll('.shell-pages button:not(.fold)');
      pages.forEach(button => button.onclick = () => {
        pages.forEach((b,i) => {
          b.setAttribute('aria-pressed',b===button);
          get('.shell-content').children[i].hidden = b!==button;
        });
      });
      mode.onchange = () => {
        const open = mode.value!=='off';
        if (open) lastMode = mode.value;
        fold.setAttribute('aria-pressed',open);
        get('.shell-vis').hidden = !open;
        for(const pane of get('.shell-vis').children) {
          pane.hidden = (pane.getAttribute('kind')==='spectrogram') !== (mode.value==='map');
        }
        updateLayout();
      };
      fold.onclick = () => {
        mode.value = mode.value==='off' ? lastMode : 'off';
        mode.onchange();
      };
      updateLayout();
    }
  }
  customElements.define('shell-demo',ShellDemo);
})();
