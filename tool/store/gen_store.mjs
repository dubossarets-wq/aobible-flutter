// Рекламные кадры «Колоса» для App Store и Google Play: шаблон frame.html → PNG (Playwright, Chromium).
//
//   node tool/store/gen_store.mjs [--only 01] [--sizes ios69,ios65,play] [--lang ru,en]
//
// Снимки экрана — из папки магазинов (iPhone — снимки симулятора, ios-native-store.yml; Android — снимки
// веб-версии 1080×2160). Готовые кадры — OUT/<магазин>/<язык>/<размер>/NN-имя.png
import { readFileSync, mkdirSync, existsSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL, fileURLToPath } from 'node:url';

const { chromium } = await import(pathToFileURL('G:/Kolos/AO Bible/node_modules/playwright-core/index.mjs').href);

const HERE = path.dirname(fileURLToPath(import.meta.url));
const STORE = 'G:/stude/Desktop/Колос-магазины';
const OUT = path.join(STORE, '2026-12');
const IOS_SHOTS = path.join(STORE, 'app-store/raw-simulator-1320x2868');
const PLAY_SHOTS = path.join(STORE, 'google-play/{lang}/screenshots-1080x2160'); // у Google Play снимки на обоих языках
const ICON = path.join(HERE, '../../assets/brand/icons/default.png');
const glyph = readFileSync(path.join(HERE, 'glyph.svg'), 'utf8');

// [снимок, деталь [x0,y0,x1,y1], ночь?, русский заголовок, подпись, английский заголовок, подпись]
const IOS = [
  ['01-reading', [0, 0.095, 1, 0.25], false,
    'Библия, которую приятно читать', 'Синодальный и десятки других переводов. Без интернета и без рекламы.',
    'A Bible that is a joy to read', 'The Synodal and dozens of other translations. Offline and ad-free.'],
  ['03-word', [0.02, 0.81, 0.98, 0.945], false,
    'Нажмите на слово — откроется словарь Стронга', 'Еврейский и греческий оригинал, значение и все места, где встречается слово.',
    'Tap a word to open Strong’s', 'The Hebrew and Greek original, its meaning and every place it appears.'],
  ['05-interlinear', [0.03, 0.6, 0.97, 0.82], false,
    'Подстрочник под каждым словом', 'Оригинал, номер Стронга и перевод — слово за словом.',
    'An interlinear under every word', 'The original, the Strong’s number and the translation, word by word.'],
  ['04-guide', [0.03, 0.68, 0.97, 0.93], false,
    'Всё о стихе на одном экране', 'Слова оригинала, толкования, параллельные места и разночтения.',
    'Everything about a verse in one place', 'Original words, commentaries, cross-references and textual variants.'],
  ['11-reading-dark', [0, 0.095, 1, 0.33], true,
    'Спокойное чтение вечером', 'Тёмная тема бережёт глаза, а чтец прочитает главу вслух.',
    'Calm reading at night', 'The dark theme is easy on the eyes, and a narrator reads the chapter aloud.'],
  ['07-search', [0.03, 0.24, 0.97, 0.47], false,
    'Найдёт любое слово и место', 'Пишите «Ин 3:16», «любовь» или «фс 4» — поиск поймёт.',
    'Finds any word or passage', 'Type “John 3:16”, “love” or “phil 4” and search understands.'],
  ['06-plans', [0.04, 0.09, 0.96, 0.36], false,
    'Читайте по плану каждый день', 'Стих дня, планы чтения и напоминания в удобное время.',
    'Read on a plan every day', 'A verse of the day, reading plans and reminders at the time you choose.'],
  ['09-library', [0.03, 0.23, 0.97, 0.43], false,
    'Переводы, словари и аудиокниги', 'Скачайте нужное один раз и читайте без сети.',
    'Translations, dictionaries and audiobooks', 'Download what you need once and read without a connection.'],
  ['08-appearance', [0.06, 0.395, 0.94, 0.6], false,
    'Тема, шрифт и размер под ваши глаза', 'Светлая, тёплая, сепия, тёмная и чёрная темы.',
    'Theme, font and size to suit your eyes', 'Light, warm, sepia, dark and black themes.'],
];
const PLAY = [
  ['1-reading', [0, 0.075, 1, 0.24], false, ...IOS[0].slice(3)],
  ['3-word', [0.04, 0.272, 0.96, 0.39], false, ...IOS[1].slice(3)],
  ['2-select', [0.03, 0.262, 0.97, 0.318], false,
    'Выделяйте, отмечайте, делитесь', 'Цвета, закладки, заметки, проповеди и картинки со стихом.',
    'Highlight, save and share', 'Colours, bookmarks, notes, sermons and verse images.'],
  ['4-parallel', [0, 0.43, 1, 0.6], false,
    'Два перевода рядом', 'Сравнивайте тексты стих за стихом в двух окнах.',
    'Two translations side by side', 'Compare texts verse by verse in two panes.'],
  ['9-dark', [0, 0.1, 1, 0.322], true, ...IOS[4].slice(3)],
  ['6-search', [0.04, 0.46, 0.96, 0.67], false, ...IOS[5].slice(3)],
  ['5-plans', [0.04, 0.16, 0.96, 0.6], false, ...IOS[6].slice(3)],
  ['7-library', [0.03, 0.43, 0.97, 0.62], false, ...IOS[7].slice(3)],
  ['8-appearance', [0.03, 0.38, 0.97, 0.53], false, ...IOS[8].slice(3)],
];

const SIZES = {
  ios69: { store: 'app-store', dir: '6.9in-1320x2868', w: 1320, h: 2868, os: 'ios', list: IOS, shots: IOS_SHOTS, shot: [1320, 2868] },
  ios65: { store: 'app-store', dir: '6.5in-1284x2778', w: 1284, h: 2778, os: 'ios', list: IOS, shots: IOS_SHOTS, shot: [1320, 2868] },
  play: { store: 'google-play', dir: 'promo-1080x1920', w: 1080, h: 1920, os: 'android', list: PLAY, shots: PLAY_SHOTS, shot: [1080, 2160] },
};

const arg = (k, d) => {
  const i = process.argv.indexOf(k);
  return i > 0 ? process.argv[i + 1] : d;
};
const only = arg('--only');
const sizes = arg('--sizes', 'ios69,ios65,play').split(',');
const langs = arg('--lang', 'ru,en').split(',');

const fileUrl = (p) => pathToFileURL(p).href;
const browser = await chromium.launch({ executablePath: path.join(process.env.LOCALAPPDATA, 'ms-playwright/chromium_headless_shell-1259/chrome-headless-shell-win64/chrome-headless-shell.exe') });
let n = 0;
for (const key of sizes) {
  const S = SIZES[key];
  for (const lang of langs) {
    const dir = path.join(OUT, S.store, lang, S.dir);
    mkdirSync(dir, { recursive: true });
    for (let i = 0; i < S.list.length; i++) {
      const [shot, crop, night, ruT, ruS, enT, enS] = S.list[i];
      if (only && !shot.startsWith(only)) continue;
      const file = path.join(S.shots.replace('{lang}', lang), shot + '.png');
      if (!existsSync(file)) throw new Error('нет снимка ' + file);
      const page = await browser.newPage({ viewport: { width: S.w, height: S.h }, deviceScaleFactor: 1 });
      const frame = {
        w: S.w, h: S.h, os: S.os, theme: night ? 'night' : 'day', shot: fileUrl(file), shotSize: S.shot, crop,
        title: (lang === 'ru' ? ruT : enT).replace(/ — /g, '&nbsp;— '), sub: lang === 'ru' ? ruS : enS, name: lang === 'ru' ? 'Колос' : 'Kolos',
        icon: fileUrl(ICON), glyph, tilt: i % 2 ? 4 : -4, dx: i % 2 ? -40 : 40, side: i % 2 ? 'right' : 'left',
        liftW: 1080, statusBg: night ? '#121212' : '#ffffff',
      };
      await page.addInitScript((f) => { window.FRAME = f; }, frame);
      await page.goto(fileUrl(path.join(HERE, 'frame.html')));
      await page.waitForSelector('body[data-ready="1"]', { timeout: 30000 });
      await page.waitForTimeout(150);
      const out = path.join(dir, `${String(i + 1).padStart(2, '0')}-${shot.replace(/^\d+-/, '')}.png`);
      await page.screenshot({ path: out });
      await page.close();
      n++;
    }
  }
}
// главная картинка Google Play 1024×500 (идёт вместе с размером play)
if (sizes.includes('play') && !only) {
  for (const lang of langs) {
    const page = await browser.newPage({ viewport: { width: 1024, height: 500 }, deviceScaleFactor: 1 });
    const shots = ['1-reading', '9-dark'].map((n) => fileUrl(path.join(PLAY_SHOTS.replace('{lang}', lang), n + '.png')));
    const sub = lang === 'ru' ? 'Библия со словарём Стронга, подстрочником и живым чтением' : 'The Bible with Strong’s, an interlinear and narrated audio';
    await page.addInitScript((f) => { window.FRAME = f; }, { icon: fileUrl(ICON), glyph, shots, name: lang === 'ru' ? 'Колос' : 'Kolos', sub });
    await page.goto(fileUrl(path.join(HERE, 'feature.html')));
    await page.waitForSelector('body[data-ready="1"]', { timeout: 30000 });
    await page.waitForTimeout(150);
    await page.screenshot({ path: path.join(OUT, 'google-play', lang, 'feature-1024x500.png') });
    await page.close();
    n++;
  }
}
await browser.close();
console.log(`${n} кадров → ${OUT}`);
