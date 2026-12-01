// Genera los íconos de la PWA / apps nativas en public/icons/.
//
//   node scripts/generate-icons.mjs [ruta-al-logo.png]
//
// Fuente por defecto: brand/fulvo-escudo-claro-2048.png (escudo FULVO claro, vectorizado
// del logo original en brand/fulvo-escudo-claro.svg). Antes: public/goaldemy.png (la pelota blanca del logo, fondo
// transparente — la misma que usan favicon y apple-touch-icon). Mide ~194px,
// así que el upscale a 512 queda un poco blando: si algún día hay un master
// vectorial o de 1024px, pasalo como argumento y regenerá.
//
// Salidas:
//   icon-192.png            ícono "any" (fondo oscuro, pelota al 66%)
//   icon-512.png            ícono "any"
//   icon-maskable-512.png   "maskable": la pelota entra en la zona segura (círculo del 80%)
//   apple-touch-icon-180.png  iOS (sin transparencia, iOS redondea solo)
//
// Apps nativas / tiendas (además de lo de arriba):
//   store/app-store-1024.png   App Store: 1024×1024, SIN canal alfa (Apple lo rechaza si tiene)
//   store/play-store-512.png   Ficha de Google Play: 512×512
//   ios/…/AppIcon-512@2x.png   ícono del proyecto iOS (mismo 1024 sin alfa)
//   android/…/mipmap-*/        ic_launcher (cuadrado), ic_launcher_round (círculo) y
//                              ic_launcher_foreground (adaptive: logo en la zona segura de 66/108 dp)
//   android/…/values/ic_launcher_background.xml   fondo del adaptive (#0b1220)
//   android/…/drawable-*/ic_stat_fulvo.png        ícono chico de notificación (blanco + alfa)
//   splash de Android (todas las densidades) y de iOS (2732²): pelota centrada sobre #0b1220
// Si las carpetas android/ o ios/ no existen, esas salidas se saltean.
import { mkdir, writeFile, access } from 'node:fs/promises'
import path from 'node:path'
import sharp from 'sharp'

const SRC = process.argv[2] || 'brand/fulvo-escudo-claro-2048.png'
const OUT = 'public/icons'
const BG = '#0b1220' // fondo del body (src/style.css)

const targets = [
  { file: 'icon-192.png', size: 192, scale: 0.66 },
  { file: 'icon-512.png', size: 512, scale: 0.66 },
  { file: 'icon-maskable-512.png', size: 512, scale: 0.56 },
  { file: 'apple-touch-icon-180.png', size: 180, scale: 0.7 },
]

await mkdir(OUT, { recursive: true })

for (const t of targets) {
  const inner = Math.round(t.size * t.scale)
  const logo = await sharp(SRC)
    .resize(inner, inner, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 }, kernel: 'lanczos3' })
    .png()
    .toBuffer()
  await sharp({ create: { width: t.size, height: t.size, channels: 4, background: BG } })
    .composite([{ input: logo, gravity: 'center' }])
    .flatten({ background: BG })
    .png({ compressionLevel: 9 })
    .toFile(path.join(OUT, t.file))
  console.log(`  ✓ ${t.file} (${t.size}px)`)
}

// ───────────────────────── Nativo / tiendas ─────────────────────────
const exists = (p) => access(p).then(() => true, () => false)
const hex = BG.replace('#', '')
const BG_RGB = { r: parseInt(hex.slice(0, 2), 16), g: parseInt(hex.slice(2, 4), 16), b: parseInt(hex.slice(4, 6), 16) }

async function logoAt(px) {
  return sharp(SRC).resize(px, px, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 }, kernel: 'lanczos3' }).png().toBuffer()
}
/** Lienzo w×h con fondo BG y el logo centrado (lado = frac del lado menor). Sin alfa. */
async function onBg(w, h, frac, out, { round = false } = {}) {
  const logo = await logoAt(Math.round(Math.min(w, h) * frac))
  let img = sharp({ create: { width: w, height: h, channels: 4, background: BG } }).composite([{ input: logo, gravity: 'center' }])
  if (round) {
    const mask = Buffer.from(`<svg width="${w}" height="${h}"><circle cx="${w / 2}" cy="${h / 2}" r="${w / 2}" fill="#fff"/></svg>`)
    const flat = await img.png().toBuffer()
    img = sharp(flat).composite([{ input: mask, blend: 'dest-in' }])
    return img.png({ compressionLevel: 9 }).toFile(out)
  }
  return img.flatten({ background: BG_RGB }).removeAlpha().png({ compressionLevel: 9 }).toFile(out)
}

await mkdir('store', { recursive: true })
await onBg(1024, 1024, 0.62, 'store/app-store-1024.png')
await onBg(512, 512, 0.62, 'store/play-store-512.png')
console.log('  ✓ store/app-store-1024.png (sin alfa) · store/play-store-512.png')

const IOS_ICON = 'ios/App/App/Assets.xcassets/AppIcon.appiconset/AppIcon-512@2x.png'
if (await exists('ios/App/App/Assets.xcassets')) {
  await onBg(1024, 1024, 0.62, IOS_ICON)
  for (const f of ['splash-2732x2732.png', 'splash-2732x2732-1.png', 'splash-2732x2732-2.png']) {
    await onBg(2732, 2732, 0.16, `ios/App/App/Assets.xcassets/Splash.imageset/${f}`)
  }
  console.log('  ✓ iOS: AppIcon 1024 + splash')
}

const RES = 'android/app/src/main/res'
if (await exists(RES)) {
  const DENS = { mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 }
  for (const [d, k] of Object.entries(DENS)) {
    const dir = `${RES}/mipmap-${d}`
    await mkdir(dir, { recursive: true })
    const legacy = Math.round(48 * k)
    await onBg(legacy, legacy, 0.62, `${dir}/ic_launcher.png`)
    await onBg(legacy, legacy, 0.58, `${dir}/ic_launcher_round.png`, { round: true })
    // Adaptive: lienzo de 108 dp; el sistema recorta hasta 66 dp → logo a ~44% del lienzo.
    const fg = Math.round(108 * k)
    const logo = await logoAt(Math.round(fg * 0.44))
    await sharp({ create: { width: fg, height: fg, channels: 4, background: { r: 0, g: 0, b: 0, alpha: 0 } } })
      .composite([{ input: logo, gravity: 'center' }]).png({ compressionLevel: 9 }).toFile(`${dir}/ic_launcher_foreground.png`)
    // Notificación: 24 dp, blanco puro con la forma en el alfa (Android lo tiñe).
    const nd = `${RES}/drawable-${d}`
    await mkdir(nd, { recursive: true })
    const n = Math.round(24 * k)
    const alpha = await sharp(SRC).resize(n, n, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 } }).ensureAlpha().extractChannel('alpha').toBuffer()
    await sharp({ create: { width: n, height: n, channels: 3, background: '#ffffff' } }).joinChannel(alpha).png({ compressionLevel: 9 }).toFile(`${nd}/ic_stat_fulvo.png`)
  }
  await writeFile(`${RES}/values/ic_launcher_background.xml`, `<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="ic_launcher_background">${BG}</color>\n</resources>\n`)
  // Splash (mismas medidas que genera Capacitor)
  const SPLASH = {
    drawable: [480, 320],
    'drawable-land-mdpi': [480, 320], 'drawable-land-hdpi': [800, 480], 'drawable-land-xhdpi': [1280, 720], 'drawable-land-xxhdpi': [1600, 960], 'drawable-land-xxxhdpi': [1920, 1280],
    'drawable-port-mdpi': [320, 480], 'drawable-port-hdpi': [480, 800], 'drawable-port-xhdpi': [720, 1280], 'drawable-port-xxhdpi': [960, 1600], 'drawable-port-xxxhdpi': [1280, 1920],
  }
  for (const [dir, [w, h]] of Object.entries(SPLASH)) {
    await mkdir(`${RES}/${dir}`, { recursive: true })
    await onBg(w, h, 0.3, `${RES}/${dir}/splash.png`)
  }
  console.log('  ✓ Android: mipmaps (legacy, round, adaptive), ícono de notificación y splash')
}
