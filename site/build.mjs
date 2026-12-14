import { mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import { createHash } from 'node:crypto'
import { fileURLToPath } from 'node:url'

process.chdir(fileURLToPath(new URL('.', import.meta.url)))
const out = '../dist/site'
const domain = 'https://hafifpix.doguyilmaz.com'
const repo = 'https://github.com/doguyilmaz/hafifpix'
const brew = 'brew install --cask doguyilmaz/tap/hafifpix'
const valley = await readFile('valley.svg', 'utf8')
await rm(out + '/assets', { recursive: true, force: true })
await mkdir(out + '/assets', { recursive: true })
const bytes = {}
const urls = {}
for (const source of ['assets/flight.jpg', 'assets/flight-smallest.jpg', 'assets/flight.webp',
                      'assets/icon.png', 'assets/share.jpg', '../docs/window.png',
                      '../docs/window-dark.png', 'style.css', 'app.js']) {
  const file = source.split('/').at(-1)
  const data = await readFile(source)
  const hash = createHash('sha256').update(data).digest('hex').slice(0, 12)
  bytes[file] = data.length
  urls[file] = '/assets/' + file.replace('.', '.' + hash + '.')
  await writeFile(out + urls[file], data)
}
await writeFile(out + '/_headers', await readFile('_headers'))
const kb = file => Math.round(bytes[file] / 1000) + ' KB'
const saved = file => Math.round(100 * (1 - bytes[file] / bytes['flight.jpg']))

const icons = {
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5"/>',
  moon: '<path d="M21 14.5A9 9 0 0 1 9.5 3 9 9 0 1 0 21 14.5Z"/>',
  terminal: '<path d="m4 6 6 6-6 6m9 0h7"/>',
  folder: '<path d="M3 8h18v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h5l3 4"/>',
  zoom: '<circle cx="10" cy="10" r="7"/><path d="m15 15 6 6M7 10h6m-3-3v6"/>',
  adjust: '<path d="M3 7h9m6 0h3M3 17h3m6 0h9"/><circle cx="15" cy="7" r="3"/><circle cx="9" cy="17" r="3"/>',
  download: '<path d="M12 3v12m-5-5 5 5 5-5M4 15v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"/>',
  slide: '<path d="m8 7-5 5 5 5m8-10 5 5-5 5"/>',
  copy: '<rect x="8" y="8" width="12" height="13" rx="3"/><path d="M15 5a2 2 0 0 0-2-2H6a3 3 0 0 0-3 3v7a2 2 0 0 0 2 2"/>',
  language: '<circle cx="12" cy="12" r="9"/><ellipse cx="12" cy="12" rx="4" ry="9"/><path d="M3 12h18"/>',
  arrow: '<path d="M6 18 18 6M7 6h11v11"/>',
}
const icon = name => `<svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${icons[name]}</svg>`
const brand = '<img src="/assets/icon.png" width="47" height="47" alt="">HafifPix'

for (const lang of ['en', 'tr']) {
  const tr = lang === 'tr'
  const pick = (en, turkish) => tr ? turkish : en
  const other = (en, turkish) => tr ? en : turkish
  const t = (en, turkish) => `<span data-alt="${other(en, turkish)}">${pick(en, turkish)}</span>`
  const attr = (name, en, turkish) =>
    `${name}="${pick(en, turkish)}" data-swap="${name}" data-alt="${other(en, turkish)}"`
  const url = domain + (tr ? '/tr' : '')
  const title = ['HafifPix — Image optimizer for Mac', 'HafifPix — Mac için görsel sıkıştırma']
  const description = [
    'Compress, resize and convert images on your Mac. Keep your originals, compare the results and save smaller files. Free and open source for Apple silicon.',
    'Görselleri Mac’inde sıkıştır, boyutlandır ve dönüştür. Orijinalleri koru, sonuçları karşılaştır ve daha küçük dosyalar kaydet. Apple silicon için ücretsiz ve açık kaynak.'
  ]
  const sections = [
    [t('Start with a folder', 'Bir klasörle başla'),
     t('Drop files or an entire folder into HafifPix. The Safe profile uses lossless compression and saves copies beside the originals.',
       'Dosyaları veya bir klasörü HafifPix’e bırak. Güvenli profil kayıpsız sıkıştırır ve kopyaları orijinallerin yanına kaydeder.')],
    [t('Check the details', 'Ayrıntıları incele'),
     t('Zoom in and compare before saving. Check the dimensions, file size and whether the photo contains location data.',
       'Kaydetmeden önce yakınlaştırıp karşılaştır. Boyutları, dosya büyüklüğünü ve fotoğrafta konum bilgisi olup olmadığını kontrol et.')],
    [t('Reuse your settings', 'Aynı ayarları tekrar kullan'),
     t('Save your format, size and quality as a profile. Watch a folder to process new arrivals or run the command-line tool in a script.',
       'Biçim, boyut ve kalite ayarlarını profil olarak kaydet. Yeni görselleri otomatik işlemek için bir klasörü izle veya komut satırı aracını kullan.')],
  ]
  const questions = [
    [t('Does every image become a WebP?', 'Her görsel WebP’ye mi dönüşür?'),
     t('No. Safe keeps the original format and uses lossless compression. The slider shows two optional lossy settings for the same JPEG. Smallest keeps it as a JPEG. Web converts it to WebP. Savings depend on the image.',
       'Hayır. Güvenli profil, dosya biçimini koruyarak kayıpsız sıkıştırır. Örnekte aynı JPEG’in iki farklı kayıplı kopyasını görebilirsin. “En küçük” profilinde dosya JPEG kalır. “Web” profilinde WebP’ye dönüşür. Kazanç görsele göre değişir.')],
    [t('Which Macs can run HafifPix?', 'Hangi Mac’lerde çalışır?'),
     t('You need a Mac with Apple silicon (M1 or later) running macOS 15 or later.', 'Apple silicon işlemcili (M1 veya üzeri) ve macOS 15 veya daha yeni bir sürüm kullanan bir Mac gerekir.')],
    [t('Which formats can I use?', 'Hangi biçimler destekleniyor?'),
     t('Optimize PNG, JPEG, GIF, SVG and WebP. You can also import HEIC and AVIF for conversion. Choose WebP, PNG, JPEG, HEIC or AVIF output where supported.',
       'PNG, JPEG, GIF, SVG ve WebP dosyalarını sıkıştırabilirsin. HEIC ve AVIF dosyalarını da dönüştürmek için açabilirsin. Desteklenen durumlarda WebP, PNG, JPEG, HEIC veya AVIF olarak kaydedebilirsin.')],
    [t('Do my photos leave my Mac?', 'Fotoğraflarım Mac’imden çıkar mı?'),
     t('HafifPix processes images locally. The app contacts GitHub to check for updates every two hours by default. Choose manual updates in Settings to turn that off. This page uses a sample photo and checks GitHub for the latest download.',
       'HafifPix görselleri Mac’inde işler. Uygulama varsayılan olarak iki saatte bir GitHub’dan güncellemeleri kontrol eder. Ayarlarda elle kontrolü seçerek bunu kapatabilirsin. Bu sayfa örnek bir fotoğraf kullanır ve en son sürüm için GitHub’a bağlanır.')],
    [t('What happens to my original files?', 'Orijinal dosyalarıma ne olur?'),
     t('New installations save separate copies by default. For example, photo.jpg becomes photo-hafif.jpg. If you choose Overwrite, only a smaller, verified result can replace the original. You can undo that change during the same session.',
       'Yeni kurulumlarda varsayılan olarak ayrı bir kopya kaydedilir. Örneğin photo.jpg dosyasının kopyası photo-hafif.jpg olur. Üzerine yazmayı seçersen yalnızca daha küçük ve doğrulanmış bir sonuç orijinalin yerini alır. Aynı oturumda bu işlemi geri alabilirsin.')],
    [t('Is it free?', 'Ücretsiz mi?'),
     t('Yes. HafifPix is open source under the GPL. No account or subscription is required.', 'Evet. HafifPix GPL lisanslı ve açık kaynaklıdır. Hesap veya abonelik gerekmez.')],
  ]
  const outputs = [
    { file: 'flight-smallest.jpg', format: 'JPEG', label: t('Smallest · Lossy','En küçük · Kayıplı') },
    { file: 'flight.webp', format: 'WebP', label: t('Web · Lossy','Web · Kayıplı') },
  ]
  const download = `<a class="download" href="${repo}/releases/latest">${icon('download')}${t('Download for Mac','Mac için indir')}</a>`
  const html = `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title data-alt="${other(...title)}">${pick(...title)}</title>
<meta name="description" ${attr("content", ...description)}>
<link rel="canonical" href="${url}">
<link rel="alternate" hreflang="en" href="${domain}">
<link rel="alternate" hreflang="tr" href="${domain}/tr">
<link rel="alternate" hreflang="x-default" href="${domain}">
<meta property="og:type" content="website">
<meta property="og:locale" ${attr('content','en_US','tr_TR')}>
<meta property="og:title" ${attr("content", ...title)}>
<meta property="og:description" ${attr("content", ...description)}>
<meta property="og:url" content="${url}">
<meta property="og:image" content="${domain}/assets/share.jpg">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="/assets/icon.png">
<link rel="stylesheet" href="/assets/style.css">
<script src="/assets/app.js" defer></script>
</head>
<body id="top">
<main>
<div class="sky">
<header>
  <a class="brand" href="#top">${brand}</a>
  <nav ${attr('aria-label','Main','Ana menü')}>
    <a href="#app">${t('How it works','Nasıl çalışır?')}</a>
    <a href="#faq">${t('FAQ','SSS')}</a>
    <a href="${repo}">GitHub ${icon('arrow')}</a>
    <a class="language" href="${pick('/tr','/')}" lang="${other('en','tr')}" hreflang="${other('en','tr')}">${icon('language')}${t('Türkçe','English')}</a>
    <button hidden id="theme" ${attr('aria-label','Dark theme','Koyu tema')}>${icon('moon')}${icon('sun')}</button>
  </nav>
</header>
  <section class="hero">
    <div class="intro">
      <h1>${t('Big photos.', 'Büyük kareler.')}<br>${t('Small files.', 'Küçük dosyalar.')}</h1>
      <p>${t('Compress, resize and convert images right on your Mac. By default, HafifPix saves a lossless copy in the original format.',
        'Görsellerini Mac’inde sıkıştır, boyutlandır ve dönüştür. HafifPix varsayılan olarak biçimi korur ve kayıpsız bir kopya kaydeder.')}</p>
      <div class="actions">${download}<a href="#install">${icon('terminal')}Homebrew</a></div>
      <small>Apple silicon &nbsp;·&nbsp; macOS 15+ &nbsp;·&nbsp; ${t('Free & open source','Ücretsiz ve açık kaynak')}</small>
    </div>
    <figure>
      <div class="compare">
        <img id="result" src="/assets/flight-smallest.jpg" width="900" height="720" fetchpriority="high" ${attr('alt','A colorful hot air balloon against a blue sky','Mavi gökyüzünde renkli bir sıcak hava balonu')}>
        <img class="original" src="/assets/flight.jpg" width="900" height="720" fetchpriority="high" alt="">
        <span class="before">${t('Original JPEG','Orijinal JPEG')} · ${kb('flight.jpg')}</span>
        <span class="after" aria-live="polite">${outputs.map(({file, format}, i) =>
          `<span ${i ? 'hidden' : ''}>${format} · ${kb(file)}</span>`).join('')}</span>
        <div class="hint">${t('Drag to compare','Karşılaştırmak için sürükle')}</div>
        <div class="divider">${icon('slide')}</div>
        <input hidden type="range" min="0" max="100" value="50" ${attr('aria-label','Original JPEG visible','Orijinal JPEG’in görünür kısmı')} aria-describedby="example">
      </div>
      <figcaption id="example">
        <div class="formats" hidden role="group" ${attr('aria-label','Output format','Çıktı biçimi')}>
          ${outputs.map(({file, format}, i) =>
            `<button data-src="/assets/${file}" aria-pressed="${i === 0}">${format}</button>`).join('')}
        </div>
        <div class="savings" aria-live="polite">
          ${outputs.map(({file, label}, i) =>
            `<div ${i ? 'hidden' : ''}>${label} <strong>${t(saved(file) + '% smaller','%' + saved(file) + ' daha küçük')}</strong></div>`).join('')}
        </div>
      </figcaption>
      <small hidden role="alert" id="sample-error">${t('Could not load this example. Try again.', 'Örnek yüklenemedi. Tekrar dene.')}</small>
    </figure>
  </section>
  ${valley}
</div>
<div class="showcase">
  <section id="app">
    <div class="screen">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="/assets/window-dark.png">
        <img loading="lazy" src="/assets/window.png" width="1560" height="1096" ${attr('alt','HafifPix results with original and output file sizes','HafifPix’te orijinal dosyaların ve kopyaların boyutları')}>
      </picture>
    </div>
    <div>
      <h2>${t('How it works', 'Nasıl çalışır?')}</h2>
      ${sections.map(([heading, text], i) => `<div class="feature">${icon(['folder','zoom','adjust'][i])}<h3>${heading}</h3><p>${text}</p></div>`).join('\n')}
    </div>
  </section>
</div>
  <section id="install">
    <div><img class="install-icon" width="88" height="88" loading="lazy" src="/assets/icon.png" alt=""><h2>${t('Get HafifPix', 'HafifPix’i indir')}</h2><a href="${repo}/releases/latest" id="release">${t('Release notes', 'Sürüm notları')}</a></div>
    <div>
      <p>${t('Open the disk image and drag HafifPix to Applications.', 'Disk görüntüsünü aç ve HafifPix’i Uygulamalar klasörüne sürükle.')}</p>
      ${download}
      <p>${t('Or install the app and the hafif CLI with Homebrew.', 'Uygulamayı ve hafif komut satırı aracını Homebrew ile de kurabilirsin.')}</p>
      <div class="command"><code>${brew}</code><button hidden type="button" ${attr('aria-label','Copy command','Komutu kopyala')}>${icon('copy')}</button></div>
      <small role="status"></small>
    </div>
  </section>
  <section id="faq">
    <h2>${t('Questions', 'Sık sorulan sorular')}</h2>
    <div>${questions.map(([q,a]) => `<details><summary>${q}</summary><p>${a}</p></details>`).join('\n')}</div>
  </section>
</main>
<footer>
  <a class="brand" href="#top">${brand}</a>
  <a href="${repo}#readme">${t('Documentation','Belgeler')}</a>
  <a href="${repo}/issues">${t('Support','Destek')}</a>
  <a href="${repo}/blob/main/LICENSE">${t('License','Lisans')}</a>
</footer>
</body>
</html>\n`
  const page = html.replaceAll(/\/assets\/([\w.-]+)/g, (_, file) => {
    if (!urls[file]) throw new Error('Missing asset ' + file)
    return urls[file]
  })
  await writeFile(out + (tr ? '/tr.html' : '/index.html'), page)
}
await writeFile(out + '/robots.txt', 'User-agent: *\nAllow: /\nSitemap: ' + domain + '/sitemap.xml\n')
await writeFile(out + '/sitemap.xml', `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>${domain}</loc></url><url><loc>${domain}/tr</loc></url>
</urlset>\n`)
await writeFile(out + '/404.html', `<!doctype html><html lang="en"><meta charset="utf-8"><title>Page not found · HafifPix</title><link rel="stylesheet" href="${urls['style.css']}"><main><section><h1>Page not found</h1><a href="/">HafifPix</a></section></main></html>`)
