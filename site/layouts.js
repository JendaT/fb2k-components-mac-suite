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
      appearance: 'Give SimPlaylist just over half the width. Leave a slim strip for the waveform and the bottom quarter for the visualizers. Enable album colors in SimPlaylist and analog VU meters in Level Meter.'
    },
    'album-focus': {
      description: 'A wall of album covers with the waveform above and playback controls below.',
      plugins: ['simplaylist','waveform','playback-controls'],
      appearance: 'The layout opens SimPlaylist in Grid view. Drag the dividers to leave most of the window for covers, then choose a tile size that fits your screen.'
    },
    'three-columns': {
      description: 'A JL Shell–inspired layout built with standard splitters. <a href="#shell">Try the interactive JL Shell demo →</a>',
      plugins: ['plorg','simplaylist','scrobble','spectrum','vectorscope','playback-controls','waveform'],
      appearance: 'Drag the dividers to leave narrow columns for your playlists and Last.fm history. Give the middle column to SimPlaylist and its two visualizers. Enable album colors in SimPlaylist.'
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

  function showLayout(id, name) {
    const kinds = id==='album-focus' ? [] : ['spectrum','vectorscope'];
    if (id==='listening-room') kinds.push('levelmeter');
    slot.innerHTML = `
      <div class="layout-player ${id}">
        <button class="layout-preview" aria-label="Enlarge the foobar2000 layout">
          <img loading="lazy" src="img/scenes/${id}.webp" alt="foobar2000 with the ${name} layout and Pink Floyd albums">
          <span>${name} · Pink Floyd</span>
        </button>
        <playback-preview kind="waveform"></playback-preview>
        ${kinds.length ? `<div class="layout-vis">${kinds.map(kind=>
          `<playback-preview compact kind="${kind}" aria-label="${catalog.find(c=>c.id===kind).name}"></playback-preview>`
        ).join('')}</div>` : ''}
      </div>`;
    slot.querySelector('.layout-preview').onclick = expandLayout;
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
    get('figcaption').textContent = 'Silent preview · Drag the waveform to seek.' +
      (id==='album-focus' ? '' : ' Last.fm shows sample listening history.');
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
          <div class="side-scroll"><img src="img/scenes/shell-${top}.webp" alt="${title}"></div>
        </div>
        <div class="shell-bottom"><img src="img/scenes/shell-${drawer}.webp" alt="${label}"></div>
      </div>`;
  }

  class ShellDemo extends HTMLElement {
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
                <img src="img/scenes/shell-playlist.webp" alt="SimPlaylist playing Time by Pink Floyd">
                <img src="img/scenes/shell-hero.webp" alt="Now Playing · Time from The Dark Side of the Moon" hidden>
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
          const bio = side.querySelector('.shell-inspector .side-scroll img');
          if (bio) bio.src = 'img/scenes/shell-'+(bottom.hidden ? 'biography' : 'bio')+'.webp';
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
      // Artwork is kept outside Git. Keep the demo usable on a fresh checkout.
      const fallback = {
        sidebar: 'Playlists\nPink Floyd<b>Studio albums</b>Early years\nThe Wall\nPulse · Live\nDeep cuts\n\nOn rotation\nAfter midnight\nSunday mornings\nLong drives',
        playlist: 'The Dark Side of the Moon · Pink Floyd\n\n01    Speak to Me\n02    On the Run<b>03    Time</b>04    The Great Gig in the Sky\n05    Money\n06    Us and Them\n07    Any Colour You Like\n08    Brain Damage\n09    Eclipse\n\nWish You Were Here · Pink Floyd\n\n01    Shine On You Crazy Diamond\n02    Welcome to the Machine\n03    Have a Cigar\n04    Wish You Were Here',
        hero: '<strong>Time</strong>Pink Floyd\nThe Dark Side of the Moon',
        queue: 'Queue · 9 tracks\n\nWish You Were Here\nPigs (Three Different Ones)\nMother\nBrain Damage\nWelcome to the Machine\nIn the Flesh\nThe Great Gig in the Sky\nPigs on the Wing\nAnother Brick in the Wall',
        biography: '<b>Pink Floyd</b>London · 1965\nProgressive rock\nPsychedelic rock\n\nThe Dark Side of the Moon\nWish You Were Here\nAnimals\nThe Wall',
        inspector: 'Last.fm · Recent tracks\n\nTime\nWish You Were Here\nDogs\nAnother Brick in the Wall\nHigh Hopes\nEchoes\nAstronomy Domine'
      };
      for (const img of this.querySelectorAll('img')) {
        img.onerror = () => {
          const panel = document.createElement('div');
          panel.className = 'shell-fallback';
          panel.hidden = img.hidden;
          panel.innerHTML = fallback[img.src.split('shell-').pop().split('.')[0]] || fallback.biography;
          img.replaceWith(panel);
        };
      }
      updateLayout();
    }
  }
  customElements.define('shell-demo',ShellDemo);
})();
