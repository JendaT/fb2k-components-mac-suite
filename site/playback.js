// The same silent track runs on the catalog card and in the seekbar guide.
(() => {
  const hz = 25;
  const initialTime = 174;
  const tracks = new Map();

  // Each 40 ms frame contains four bytes: left peak/RMS, then right peak/RMS.
  function measurements(data) {
    if (!tracks.has(data)) {
      const file = data+'levels.bin';
      const count = dataFiles[file] / 4;
      if (!count) return null;
      let strip;
      const waveform = () => strip ??= fetch(file,{priority:'high'}).then(async response => {
        const levels = new Uint8Array(await response.arrayBuffer());
        if (levels.length !== count*4) throw Error('Missing waveform measurements');
        return renderStrip(levels);
      }).catch(() => null);
      const preview = 'previews/' + data;
      tracks.set(data, {
        duration: count / hz, waveform,
        visualizers: createVisualizers(data,count),
        clip: typeof motionClip !== 'undefined' && createVisualizers(preview,motionClip.duration*hz),
        preview
      });
    }
    return tracks.get(data);
  }
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const clock = seconds => Math.floor(seconds/60) + ':' + String(Math.floor(seconds%60)).padStart(2,'0');
  const wrap = (seconds, duration) => (seconds + duration) % duration;

  // Paint split stereo once. Left rises above the axis, right falls below it.
  function renderStrip(trackLevels) {
    const canvas = document.createElement('canvas');
    canvas.width = trackLevels.length / 4;
    canvas.height = 320;
    const ctx = canvas.getContext('2d');
    ctx.translate(0,160);
    for (const [channel, direction] of [[0,-1],[2,1]]) {
      for (const layer of [0,1]) {
        const color = ctx.createLinearGradient(0,0,0,direction * (layer ? 69 : 160));
        const stops = layer ? ['#fffaff','#d9ccff','#b599ff'] : ['#b79fff','#8165bd','#392d59'];
        stops.forEach((value,i) => color.addColorStop(i/2,value));
        ctx.fillStyle = color;
        ctx.beginPath();
        ctx.moveTo(0,0);
        for (let x=0; x<canvas.width; x++) {
          const value = trackLevels[x*4 + channel + layer];
          ctx.lineTo(x,direction * value * .8);
        }
        ctx.lineTo(canvas.width,0);
        ctx.fill();
      }
    }
    return canvas;
  }

  // Only one clock runs. The catalog hands it from the seekbar to a card
  // on hover or keyboard focus. Each layout shares one clock across all its panels.
  const visible = new Set();
  const positions = new Map();
  let active, frame, last, hovered, focused;

  function tick(now) {
    if(last != null) active.time = wrap(active.time + (now-last)/1000,active.duration);
    last = now;
    for(const preview of visible) if(preview.state === active) preview.paint();
    frame = requestAnimationFrame(tick);
  }

  function sync() {
    cancelAnimationFrame(frame);
    last = null;
    const guide = [...visible].find(p=>!p.card);
    const target = (visible.has(hovered) && hovered) || (visible.has(focused) && focused) || guide
      || [...visible].find(p=>p.kind==='waveform');
    active = target?.state;
    if (!active || document.hidden || !active.playing) return;
    target.loadFull?.();
    frame = requestAnimationFrame(tick);
  }

  // Give nearby screenshots first use of the connection. A failed image
  // must not prevent playback in the other panels.
  function imagesReady(container) {
    if (!container) return Promise.resolve();
    const images = [...container.querySelectorAll('img:not([hidden])')].filter(img => {
      const box = img.getBoundingClientRect();
      return box.width && box.bottom > 0 && box.top < innerHeight + 350;
    });
    return Promise.allSettled(images.map(img => img.decode()));
  }

  document.addEventListener('visibilitychange',sync);
  motion.addEventListener('change',()=>{
    for(const state of positions.values()) state.playing = !motion.matches;
    for(const preview of visible) preview.updateButton();
    sync();
  });

  class PlaybackPreview extends HTMLElement {
    connectedCallback() {
      const compact = this.hasAttribute('compact');
      const kind = this.kind = this.getAttribute('kind');
      const wave = kind==='waveform';
      const card = this.card = this.closest('.card');
      const player = this.closest('shell-demo, .layout-player');
      const track = measurements(demo.data);
      if (!track) {
        this.textContent = 'Preview unavailable';
        return;
      }
      const { duration, visualizers } = track;
      const group = player ? (player.matches('shell-demo') ? 'shell' : 'layouts') : kind;
      const key = demo.key + '/' + group;
      if (!positions.has(key)) positions.set(key,{time:initialTime,duration,playing:!motion.matches});
      const state = this.state = positions.get(key);
      this.innerHTML = `
        <div class="timeline" aria-hidden="true">
          <canvas></canvas>${wave?'<span class="playhead"></span>':''}
        </div>` + (compact ? '' : `
        <div class="transport">
          <button type="button"></button>
          <span>${demo.track}</span>
          <input type="range" min="0" max="${duration}" step="0.1" aria-label="Seek in silent preview">
          <span class="length"></span>
        </div>`);
      const canvas = this.querySelector('canvas');
      const ctx = canvas.getContext('2d');
      const chip = this.querySelector('.playhead');
      const slider = this.querySelector('input');
      // In a full layout the range control covers the whole waveform.
      if (player && slider) {
        const timeline = this.querySelector('.timeline');
        timeline.removeAttribute('aria-hidden');
        timeline.append(slider);
      }
      const button = this.querySelector('button');
      const length = this.querySelector('.length');
      let width, height, speed, render, strip;

      function drawWave(position) {
        if (!strip) return;
        if (player) {
          const x = width * position / duration;
          ctx.clearRect(0,0,width,height);
          const ruler = group==='layouts' && height>=65 && width>440;
          const h = ruler ? height-18 : height;
          ctx.drawImage(strip,0,0,width,h);
          ctx.fillStyle = '#14141a80';
          ctx.fillRect(0,0,x,h);
          ctx.fillStyle = '#eeebff';
          ctx.fillRect(x,0,1.5,h);
          if (ruler) {
            ctx.fillStyle = '#383344';
            ctx.fillRect(0,h,width,1);
            ctx.font = '10px Menlo, monospace';
            ctx.textAlign = 'center';
            const step = width>820 ? 30 : 60;
            for (let t=0; t<duration; t+=step/3) {
              const tick = t/duration*width;
              ctx.fillStyle = '#625f72';
              ctx.fillRect(tick,h,1,t%step===0 ? 5 : 3);
              if(t%step===0 && tick<width-14) {
                ctx.fillStyle = '#aaa6b7';
                ctx.fillText(clock(t),Math.max(14,tick),h+15);
              }
            }
            const left = Math.min(width-39,x+2);
            ctx.fillStyle = '#eeebff';
            ctx.fillRect(left,1,37,15);
            ctx.fillStyle = '#14141a';
            ctx.fillText(clock(position),left+18,12);
          }
          return;
        }
        const h = compact ? height : height - 33;
        const center = width / 2;
        ctx.clearRect(0,0,width,height);
        ctx.fillStyle = '#363047';
        ctx.fillRect(0,h/2,width,1);
        // Draw the adjacent cycle at either end so the loop has no visual cut.
        const start = center - position*speed;
        for (let x = start > 0 ? start-duration*speed : start; x < width; x += duration*speed) {
          ctx.drawImage(strip,x,0,duration*speed,h);
          if (compact) continue;
          ctx.font = '12px Menlo, monospace';
          ctx.textAlign = 'center';
          for (let t=Math.max(0,Math.floor(-x/speed)); t<duration && x+t*speed<width; t++) {
            const tick = x+t*speed;
            ctx.fillStyle = '#57536a';
            ctx.fillRect(tick,h,1,t%5===0 ? 8 : 4);
            if (t%5===0 && t<duration-2) {
              ctx.fillStyle = '#b2adc4';
              ctx.fillText(clock(t),tick,h+24);
            }
          }
        }
        if (chip.textContent !== clock(position)) chip.textContent = clock(position);
      }

      this.paint = () => {
        if(!width || !height) return;
        const t = state.time;
        if(wave) drawWave(t);
        else if(render) render(ctx,width,height,t,compact);
        if(slider) {
          const label=clock(t);
          if(slider.getAttribute('aria-valuetext')!==label){
            slider.setAttribute('aria-valuetext',label);
            length.textContent = (wave && !player?'':label+' / ')+clock(duration);
          }
          slider.value = t;
          slider.style.setProperty('--progress', (t/duration*100).toFixed(2)+'%');
        }
      };
      this.updateButton = () => {
        if(!button) return;
        button.setAttribute('aria-label',state.playing ? 'Pause preview' : 'Play preview');
        button.innerHTML = '<svg aria-hidden="true" viewBox="0 0 24 24" fill="currentColor"><path d="' +
          (state.playing ? 'M5 4h5v16H5zM14 4h5v16h-5z' : 'M6 3l15 9-15 9z') + '"/></svg>';
      };
      if (!compact) {
        const seek = t => {
          state.time=t;
          for(const p of visible) if(p.state===state)p.paint();
        };
        button.onclick = () => { state.playing = !state.playing; this.updateButton(); sync(); };
        slider.oninput = () => seek(slider.valueAsNumber);
        if(wave && !player)canvas.onclick = e => seek(wrap(state.time + (e.offsetX-width/2)/speed,duration));
      }
      const events = new AbortController();
      if(card){
        const options={signal:events.signal};
        card.addEventListener('pointerenter',e=>{
          if(e.pointerType!=='touch'){hovered=this;sync();}
        },options);
        card.addEventListener('pointerleave',()=>{if(hovered===this)hovered=null;sync();},options);
        card.addEventListener('focus',()=>{if(card.matches(':focus-visible')){focused=this;sync();}},options);
        card.addEventListener('blur',()=>{if(focused===this)focused=null;sync();},options);
      }
      const resize = new ResizeObserver(([entry]) => {
        ({width,height} = entry.contentRect);
        speed = compact ? 9 : Math.max(14,Math.min(20,width/55));
        const scale = Math.min(2,devicePixelRatio);
        canvas.width = Math.round(width*scale);
        canvas.height = Math.round(height*scale);
        ctx.scale(scale,scale);
        if (visible.has(this)) this.paint();
      });
      // Load just the frames around the starting position for a stationary
      // card. On hover or keyboard focus switch to the full track in place.
      const load = async () => {
        await imagesReady(card?.closest('.grid') || player);
        if (events.signal.aborted) return;
        if (wave) {
          strip = await track.waveform();
        } else {
          // The seekbar is the only card that moves without interaction.
          if (card && [...visible].some(p => p.card && p.kind==='waveform')) {
            await track.waveform();
            if (events.signal.aborted) return;
          }
          const file = kind==='spectrum' || kind==='spectrogram' ? 'frequencies.webp' : 'stereo.bin';
          if (card && track.clip && dataFiles[track.preview+file] &&
              state.time >= initialTime && state.time < motionClip.start + motionClip.duration) {
            const clip = await track.clip(kind);
            if (events.signal.aborted) return;
            const lead = initialTime - motionClip.start;
            const span = motionClip.duration - lead;
            render = (ctx,w,h,t) => clip(ctx,w,h,lead + wrap(t-initialTime,span),true);
            this.loadFull = () => {
              this.loadFull = null;
              visualizers(kind).then(fn => { render = fn; }).catch(() => {
                // Keep the short clip playable if the full data is unavailable.
              });
            };
            if (active===state && state.playing) this.loadFull();
          } else {
            render = await visualizers(kind);
          }
        }
        if (!events.signal.aborted && visible.has(this)) this.paint();
      };
      const nearby = new IntersectionObserver(([entry]) => {
        if (!entry.isIntersecting || events.signal.aborted) return;
        nearby.disconnect();
        load().catch(() => {
          if (events.signal.aborted) return;
          const still = catalog.find(c=>c.id===kind).shots[1]?.[0];
          if (still) this.innerHTML = `<img class="still" src="img/${still}" alt="Static ${kind} preview">`;
          this.cleanup();
          if(!compact && this.closest('#stage')) document.querySelector('#caption').textContent = 'Static preview · Playback data unavailable.';
        });
      }, {rootMargin:'350px 0px'});
      const visibility = new IntersectionObserver(([entry]) => {
        if(!this.isConnected)return;
        if(entry.isIntersecting){
          visible.add(this);
          this.updateButton();
          this.paint();
        } else visible.delete(this);
        sync();
      });
      // The gallery places the seekbar and its controls in different grid
      // rows with display:contents, so the wrapper has no box of its own.
      const target = player && wave ? player : this;
      nearby.observe(target);
      visibility.observe(target);
      resize.observe(canvas);
      this.cleanup = () => {
        events.abort();
        resize.disconnect();
        nearby.disconnect();
        visibility.disconnect();
        visible.delete(this);
        if(hovered===this)hovered=null;
        if(focused===this)focused=null;
        sync();
      };
    }
    disconnectedCallback() { this.cleanup?.(); }
  }
  customElements.define('playback-preview', PlaybackPreview);
})();
