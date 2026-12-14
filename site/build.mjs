import { copyFile, cp, mkdir, readFile, stat, writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'

process.chdir(fileURLToPath(new URL('.', import.meta.url)))
const out = '../dist/site'
const domain = 'https://hafifpix.doguyilmaz.com'
const repo = 'https://github.com/doguyilmaz/hafifpix'
const brew = 'brew install --cask doguyilmaz/tap/hafifpix'
const [before, after] = await Promise.all(['jpg', 'webp'].map(async ext =>
  (await stat('assets/flight.' + ext)).size))
const kb = size => Math.round(size / 1000) + ' KB'
const saved = Math.round(100 * (1 - after / before))

await mkdir(out, { recursive: true })
await cp('assets', out + '/assets', { recursive: true })
for (const name of ['window.png', 'window-dark.png', 'icon.png']) {
  await copyFile('../docs/' + name, out + '/assets/' + name)
}
for (const name of ['style.css', 'app.js', '_headers']) await copyFile(name, out + '/' + name)

const icons = {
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
  const t = (en, turkish) => tr ? turkish : en
  const url = domain + (tr ? '/tr' : '')
  const title = t('HafifPix — Image optimizer for Mac', 'HafifPix — Mac için görsel sıkıştırma')
  const description = t(
    'Compress, resize and convert images on your Mac. Keep your originals, compare the results and save smaller files. Free and open source for Apple silicon.',
    'Görselleri Mac’inde sıkıştır, boyutlandır ve dönüştür. Orijinalleri koru, sonuçları karşılaştır ve daha küçük dosyalar kaydet. Apple silicon için ücretsiz ve açık kaynak.'
  )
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
  const download = `<a class="download" href="${repo}/releases/latest">${icon('download')}${t('Download for Mac','Mac için indir')}</a>`
  const html = `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${title}</title>
<meta name="description" content="${description}">
<link rel="canonical" href="${url}">
<link rel="alternate" hreflang="en" href="${domain}">
<link rel="alternate" hreflang="tr" href="${domain}/tr">
<link rel="alternate" hreflang="x-default" href="${domain}">
<meta property="og:type" content="website">
<meta property="og:locale" content="${t('en_US','tr_TR')}">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${description}">
<meta property="og:url" content="${url}">
<meta property="og:image" content="${domain}/assets/share.jpg">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="/assets/icon.png">
<link rel="stylesheet" href="/style.css">
<script src="/app.js" defer></script>
</head>
<body>
<header>
  <a class="brand" href="#top">${brand}</a>
  <nav aria-label="${t('Main','Ana menü')}">
    <a href="#app">${t('How it works','Nasıl çalışır?')}</a>
    <a href="#faq">${t('FAQ','SSS')}</a>
    <a href="${repo}">GitHub ${icon('arrow')}</a>
    <a class="language" href="${t('/tr','/')}" lang="${t('tr','en')}" hreflang="${t('tr','en')}">${icon('language')}${t('Türkçe','English')}</a>
  </nav>
</header>
<main>
  <section class="hero">
    <div>
      <h1>${t('Shrink images<br>on your Mac.', 'Görselleri<br>Mac’inde küçült.')}</h1>
      <p>${t('Compress, resize and convert a whole folder in one drop. Your photos stay on your Mac, and your originals stay intact by default.',
        'Bir klasördeki tüm görselleri tek seferde sıkıştır, boyutlandır ve dönüştür. Fotoğrafların Mac’inde kalır, orijinaller varsayılan olarak korunur.')}</p>
      <div class="actions">${download}<a href="#install">Homebrew</a></div>
      <small>Apple silicon &nbsp;·&nbsp; macOS 15+ &nbsp;·&nbsp; ${t('Free & open source','Ücretsiz ve açık kaynak')}</small>
    </div>
    <figure>
      <div class="compare">
        <img src="/assets/flight.webp" width="1040" height="832" fetchpriority="high" alt="${t('A colorful hot air balloon against a blue sky','Mavi gökyüzünde renkli bir sıcak hava balonu')}">
        <img class="original" src="/assets/flight.jpg" width="1040" height="832" alt="">
        <span class="before">JPEG &nbsp;${kb(before)}</span><span class="after">WebP &nbsp;${kb(after)}</span>
        <div class="divider">${icon('slide')}</div>
        <input hidden type="range" min="0" max="100" value="50" aria-label="${t('Original JPEG visible','Orijinal JPEG’in görünür kısmı')}" aria-describedby="example">
      </div>
      <figcaption id="example">${t('Drag to compare','Karşılaştırmak için sürükle')}<strong>${t(saved + '% smaller', '%' + saved + ' daha küçük')}</strong></figcaption>
    </figure>
  </section>
  <section id="app">
    <div class="screen">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="/assets/window-dark.png">
        <img loading="lazy" src="/assets/window.png" width="1560" height="1096" alt="${t('HafifPix results with original and output file sizes','HafifPix’te orijinal dosyaların ve kopyaların boyutları')}">
      </picture>
    </div>
    <div>
      <h2>${t('How it works', 'Nasıl çalışır?')}</h2>
      ${sections.map(([heading, text]) => `<h3>${heading}</h3><p>${text}</p>`).join('\n')}
    </div>
  </section>
  <section id="install">
    <div><h2>${t('Get HafifPix', 'HafifPix’i indir')}</h2><a href="${repo}/releases/latest" id="release">${t('Release notes', 'Sürüm notları')}</a></div>
    <div>
      <p>${t('Open the disk image and drag HafifPix to Applications.', 'Disk görüntüsünü aç ve HafifPix’i Uygulamalar klasörüne sürükle.')}</p>
      ${download}
      <p>${t('Or install the app and the hafif CLI with Homebrew.', 'Uygulamayı ve hafif komut satırı aracını Homebrew ile de kurabilirsin.')}</p>
      <div class="command"><code>${brew}</code><button hidden type="button" aria-label="${t('Copy command','Komutu kopyala')}">${icon('copy')}</button></div>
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
  await writeFile(out + (tr ? '/tr.html' : '/index.html'), html)
}
await writeFile(out + '/robots.txt', 'User-agent: *\nAllow: /\nSitemap: ' + domain + '/sitemap.xml\n')
await writeFile(out + '/sitemap.xml', `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>${domain}</loc></url><url><loc>${domain}/tr</loc></url>
</urlset>\n`)
await writeFile(out + '/404.html', '<!doctype html><html lang="en"><meta charset="utf-8"><title>Page not found · HafifPix</title><link rel="stylesheet" href="/style.css"><main><section><h1>Page not found</h1><a href="/">HafifPix</a></section></main></html>')
