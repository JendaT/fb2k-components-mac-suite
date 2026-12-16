// Display the selected track, in the same 40 ms frames as the seekbar.
// The card and guide share the decoded data. No audio is loaded.
function createVisualizers(data, count) {
  const frame = i => (i + count) % count;
  const mix = (a,b,t) => a+(b-a)*t;
  const hz = value => value >= 1000 ? value/1000+'k' : value;
  const axis = value => Math.log(value/20)/Math.log(1000);
  const marks = [20,50,100,200,500,1000,2000,5000,10000,20000];
  let frequencies, stereo, meters, heat;

  function surface(w,h) {
    const canvas = document.createElement('canvas');
    canvas.width=w;
    canvas.height=h;
    return canvas.getContext('2d');
  }

  async function image(url) {
    const img = new Image();
    img.src=url;
    await img.decode();
    return img;
  }

  async function loadBands() {
    // Each column holds 224 logarithmically spaced bands from 20 Hz to 20 kHz.
    const img = await image(data+'frequencies.webp');
    const ctx = surface(img.width,img.height);
    ctx.drawImage(img,0,0);
    const pixels = ctx.getImageData(0,0,img.width,img.height).data;
    const bands = new Uint8Array(img.width*img.height);
    for(let i=0;i<bands.length;i++) bands[i]=pixels[4*i];
    return bands;
  }

  function heatMap(bands) {
    const colors = surface(256,1);
    const gradient = colors.createLinearGradient(0,0,256,0);
    for (const [stop,c] of [[0,'#020109'],[.18,'#120e2d'],[.37,'#512470'],[.52,'#ae356a'],
      [.65,'#ef643e'],[.8,'#ffc554'],[1,'#fffcc0']]) gradient.addColorStop(stop,c);
    colors.fillStyle=gradient;
    colors.fillRect(0,0,256,1);
    const lut = colors.getImageData(0,0,256,1).data;
    const ctx = surface(count,224);
    const pixels = ctx.createImageData(count,224);
    for (let i=0;i<bands.length;i++) {
      const offset=bands[i]*4;
      for(let j=0;j<4;j++) pixels.data[i*4+j]=lut[offset+j];
    }
    ctx.putImageData(pixels,0,0);
    return ctx.canvas;
  }

  function spectrogram(ctx,w,h,time,small) {
    const speed = small ? 33 : Math.max(34,w/16);
    const end = time*speed;
    ctx.drawImage(heat,w-end,0,count/25*speed,h);
    if (end < w) ctx.drawImage(heat,w-end-count/25*speed,0,count/25*speed,h);
    if (small) return;
    ctx.font='11px Menlo,monospace';
    ctx.textAlign='right';
    ctx.fillStyle='#07070ad9';
    ctx.fillRect(w-42,0,42,h);
    for(const f of marks) {
      const y = (1-axis(f))*h;
      ctx.fillStyle='#ffffff1a';
      ctx.fillRect(0,y,w-42,1);
      ctx.fillStyle='#d2cbd8';
      ctx.fillText(hz(f),w-8,Math.min(h-4,Math.max(12,y+4)));
    }
  }

  function spectrum(bands) {

    return (ctx,w,h,time,small) => {
      const width = small ? w : w-38;
      const height = small ? h : h-24;
      const tick=time*25, current=Math.floor(tick);
      ctx.fillStyle='#120f08';
      ctx.fillRect(0,0,w,h);
      const ink = ctx.createLinearGradient(0,0,width,0);
      ctx.beginPath();
      for(let i=0;i<224;i++){
        const base=(223-i)*count;
        // A short trailing average smooths the curve without losing attacks.
        let sum=0;
        for(let j=0;j<5;j++) sum+=bands[base+frame(current-j)];
        sum+=mix(bands[base+frame(current-5)],bands[base+frame(current+1)],tick-current);
        const v=sum/(6*255);
        ink.addColorStop(i/223,`rgba(255,179,25,${v*v*1.25})`);
        ctx.lineTo(i/223*width,(1-v)*height);
      }
      ctx.strokeStyle='#ffba2d';
      ctx.lineWidth=small ? 1.3 : 1.8;
      ctx.lineJoin='round';
      ctx.stroke();
      ctx.lineTo(width,height);
      ctx.lineTo(0,height);
      ctx.fillStyle=ink;
      ctx.fill();
      ctx.fillStyle='#ffe0a32b';
      for(const f of marks) ctx.fillRect(axis(f)*width,0,1,height);
      for(let db=0;db<=90;db+=10) ctx.fillRect(0,db/90*height,width,1);
      if(small)return;
      ctx.fillStyle='#c2b9a5';
      ctx.font='11px Menlo,monospace';
      ctx.textAlign='center';
      for(const f of marks){
        if(w<500 && [50,200,2000,10000].includes(f))continue;
        ctx.fillText(hz(f),Math.max(10,axis(f)*width),h-7);
      }
      for(let db=0;db<=90;db+=10) ctx.fillText(db ? '-'+db : 'dB',width+18,Math.max(12,db/90*height+4));
    };
  }

  // stereo.bin contains the native VU engine's L/R deflections, three
  // correlations and 24 projected (side, mid) points per frame.
  const stride=53;
  function sample(data,t,channel) {
    const i=Math.floor(t);
    return mix(data[frame(i)*stride+channel],data[frame(i+1)*stride+channel],t-i);
  }

  function vectorscope(data) {
    return (ctx,w,h,time,small) => {
      const t=time*25;
      const narrow=w<116;
      const radius=Math.min(h*.45,(w-(narrow?0:small?44:86))*.48);
      const cx=(w-(narrow?0:small?36:68))/2,cy=h/2;
      ctx.fillStyle='#100e09';
      ctx.fillRect(0,0,w,h);
      ctx.save();
      ctx.translate(cx,cy);
      ctx.lineWidth=1;
      ctx.strokeStyle='#766e596e';
      ctx.beginPath();
      for(const r of [radius,radius*.5]){
        ctx.moveTo(-r,0);ctx.lineTo(0,-r);ctx.lineTo(r,0);ctx.lineTo(0,r);ctx.closePath();
        ctx.stroke();
        ctx.beginPath();
        ctx.setLineDash([3,3]);
      }
      for(const a of [0,Math.PI/4,Math.PI/2,3*Math.PI/4]) {
        const d=a%(Math.PI/2) ? radius/Math.sqrt(2) : radius;
        const x=d*Math.cos(a),y=d*Math.sin(a);
        ctx.moveTo(-x,-y);ctx.lineTo(x,y);
      }
      ctx.stroke();
      ctx.setLineDash([]);
      if(!small){
        ctx.fillStyle='#a89f89';
        ctx.font='11px Menlo,monospace';
        ctx.textAlign='center';
        ctx.fillText('M',0,-radius-3);
        ctx.fillText('L',-radius*.55,-radius*.52);
        ctx.fillText('R',radius*.55,-radius*.52);
        ctx.fillText('S',radius+9,4);
      }
      // Replay short phase traces with a phosphor-like decay. Seeking
      // reconstructs the recent trail without retaining a previous frame.
      ctx.globalCompositeOperation='lighter';
      for(let age=18;age>=0;age--){
        const start=frame(Math.floor(t)-age)*stride+5;
        const k=radius/127;
        const glow=Math.exp(-(age+t%1)/5.5);
        ctx.beginPath();
        let x=0,y=0;
        for(let j=0;j<48;j+=2){
          const u=(data[start+j]-128)*k, v=(128-data[start+j+1])*k;
          if(!j)ctx.moveTo(u,v);
          else ctx.quadraticCurveTo(x,y,(x+u)/2,(y+v)/2);
          x=u; y=v;
        }
        ctx.lineTo(x,y);
        ctx.lineWidth=small?3:5;
        ctx.strokeStyle=`rgba(255,174,47,${glow*.105})`;
        ctx.stroke();
        ctx.lineWidth=small ? .9 : 1.35;
        ctx.strokeStyle=`rgba(255,217,99,${glow*.84})`;
        ctx.stroke();
      }
      ctx.restore();
      if (narrow) return;
      const bar=small?6:11;
      ctx.font='10px Menlo,monospace';
      ctx.textAlign='center';
      for(let i=0;i<3;i++){
        const v=(sample(data,t,2+i)-128)/127;
        const x=cx+radius+ (small?9:24)+i*(bar+4);
        const size=radius*.81;
        ctx.fillStyle='#444033';
        ctx.fillRect(x,cy-size,bar,size*2);
        ctx.fillStyle=v<0?'#f4544b':['#ffc444','#c2e663','#90cffb'][i];
        ctx.fillRect(x,cy,bar,-v*size);
        ctx.fillRect(x-1,cy-v*size-1,bar+2,2);
        if(!small)ctx.fillText(['Lo','Mid','Hi'][i],x+bar/2,cy+size+14);
      }
    };
  }

  function levelmeter(data,faces) {
    return (ctx,w,h,time) => {
      ctx.fillStyle='#11100d';
      ctx.fillRect(0,0,w,h);
      const scale=Math.min((w-10)/634,(h-12)/208);
      ctx.save();
      ctx.translate((w-634*scale)/2,(h-208*scale)/2);
      ctx.scale(scale,scale);
      ctx.drawImage(faces,0,0,634,208);
      for(const i of [0,1]){
        const theta=(sample(data,time*25,i)/255-.5)*96*Math.PI/180;
        ctx.save();
        ctx.translate(159+i*316,219.54);
        ctx.rotate(theta);
        ctx.beginPath();
        ctx.moveTo(0,-49);
        ctx.lineTo(0,-173.3);
        ctx.lineWidth=2.2;
        ctx.lineCap='round';
        ctx.strokeStyle='#161412';
        ctx.shadowColor='#28160170';
        ctx.shadowOffsetY=2;
        ctx.shadowBlur=3;
        ctx.stroke();
        ctx.restore();
      }
      ctx.restore();
    };
  }

  return async name => {
    if(name==='spectrum' || name==='spectrogram'){
      if (!dataFiles[data+'frequencies.webp']) throw Error('Missing frequency measurements');
      const bands = await (frequencies ??= loadBands());
      if(name==='spectrum')return spectrum(bands);
      heat ??= heatMap(bands);
      return spectrogram;
    }
    if (!dataFiles[data+'stereo.bin']) throw Error('Missing stereo measurements');
    stereo ??= fetch(data+'stereo.bin').then(async response => {
      const bytes=new Uint8Array(await response.arrayBuffer());
      if(bytes.length!==count*stride)throw Error('Missing stereo measurements');
      return bytes;
    });
    if(name==='vectorscope')return vectorscope(await stereo);
    meters ??= image('img/vu-faces.webp');
    return levelmeter(await stereo,await meters);
  };
}
