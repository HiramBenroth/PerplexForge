// node tools/render_dev_icons.js <dir> : composes knot_<n>.png + vector DEV badge → dev_<n>.png
const { chromium } = require('playwright');
const fs = require('fs');
const dir = process.argv[2];
const BADGE = `
<rect x="1.7" y="18.3" width="20.6" height="5.5" rx="1.7" fill="#ff8a3d"/>
<g fill="none" stroke="#161a22" stroke-width="1.05" stroke-linejoin="miter" stroke-linecap="butt">
  <path d="M6.85 19.55V22.55H8.25Q9.45 22.55 9.45 21.35V20.75Q9.45 19.55 8.25 19.55Z"/>
  <path d="M13.15 19.55H10.95V22.55H13.15M10.95 21.05H12.75"/>
  <path d="M14.0 19.3L15.55 22.7L17.1 19.3"/>
</g>`;
(async () => {
  const b = await chromium.launch();
  for (const n of [16, 24, 32, 48, 64, 128, 256]) {
    const p = await b.newPage({ viewport: { width: n, height: n } });
    const knot = 'data:image/png;base64,' + fs.readFileSync(`${dir}/knot_${n}.png`).toString('base64');
    await p.setContent(`<html><body style="margin:0;background:transparent">
      <div style="position:relative;width:${n}px;height:${n}px">
      <img src="${knot}" style="position:absolute;left:0;top:0;width:${n}px;height:${n}px">
      <svg style="position:absolute;left:0;top:0" width="${n}" height="${n}" viewBox="0 0 24 24">${BADGE}</svg></div></body></html>`);
    await p.screenshot({ path: `${dir}/dev_${n}.png`, omitBackground: true, clip: { x: 0, y: 0, width: n, height: n } });
  }
  await b.close();
})();
