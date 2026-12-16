// Render the main wave and the finer outer traces once. CSS moves them at different speeds.
(() => {
  const layers = Array.from(document.querySelectorAll('.signal canvas'), canvas => canvas.getContext('2d'));
  if (layers.some(ctx => !ctx)) return;
  const {sin, cos, exp, PI} = Math;
  const bell = (x, center, width) => exp(-(((x - center) / width) ** 2));
  const color = layers[0].createLinearGradient(0, 0, 1000, 0);
  for (const [stop, hex] of [
    [0,'#426aff00'], [.19,'#537efe90'], [.32,'#5596ff'], [.48,'#578bff'],
    [.61,'#8880ff'], [.76,'#ad80ff'], [.90,'#e8a4ff'], [1,'#899aff']
  ]) color.addColorStop(stop,hex);
  for (const ctx of layers) {
    ctx.scale(2, 2);
    ctx.strokeStyle = color;
    ctx.globalCompositeOperation = 'lighter';
  }
  // Spread the phases towards the treble end of the field.
  for (let i=-31; i<=140; i++) {
    const t=i/110;
    const edge = t < 0 || t > 1;
    const ctx = layers[edge ? 1 : 0];
    ctx.beginPath();
    for (let x=0; x<=1000; x++) {
      const u=x-125*t;
      const amp=15*bell(u,120,105)+86*bell(u,350,105)+170*bell(u,560,124)+92*bell(u,795,100);
      const carrier=sin(u*.022+1.15+t*5.4)*.68+cos(u*.011-1.5+t*1.9)*.32;
      const lift=65*bell(x,680,200)*cos(PI*t);
      const y=248+amp*carrier+lift+9*sin(x*.016-t*4)+amp*.065*sin(x*.052+t*9);
      ctx.lineTo(x,y);
    }
    ctx.lineWidth=edge ? .55 : .86;
    ctx.globalAlpha=edge ? .26*bell(t,.5,.61) : .22+.34*(1-sin(t*PI));
    ctx.stroke();
  }
})();
