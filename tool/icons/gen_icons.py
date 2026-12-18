# Значки «Колоса» из SVG: основной (новый) везде + варианты на выбор в приложениях (iPhone, Android).
#
#   python tool/icons/gen_icons.py
#
# Источники — tool/icons/src: default.svg (белый знак на синем градиенте, с 18.12.2026), classic.svg (прежний:
# синяя книга на белом). Остальные варианты строятся из знака default.svg. Рисует Inkscape, дальше PIL.
# Где и какого размера стоит знак в каждом файле, берётся из прежних значков (копия — BACKUP), чтобы раскладка
# (отступы адаптивного значка Android, круглый значок, заставки) осталась прежней.
import io, os, re, shutil, subprocess, sys, tempfile
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
FLUTTER = os.path.abspath(os.path.join(HERE, '..', '..'))
WEB = 'G:/Kolos/AO Bible'
BACKUP = 'G:/Kolos/tools/icons-backup-20261218'
INKSCAPE = 'C:/Program Files/Inkscape/bin/inkscape.exe'
TMP = tempfile.mkdtemp(prefix='kolos-icons-')

# ---- варианты ----
BLUE_GRAD = [('0', '#287FFF'), ('0.572048', '#005FEB'), ('0.980769', '#0055D3')]
GRAPHITE_GRAD = [('0', '#5B616B'), ('0.57', '#3A3E45'), ('0.98', '#24272C')]
# ключ: (фон — список остановок градиента или цвет, цвет знака; None — знак из classic.svg)
VARIANTS = {
    'default': (BLUE_GRAD, '#FFFFFF'),
    'classic': ('#FFFFFF', None),
    'graphite': (GRAPHITE_GRAD, '#FFFFFF'),
    'blue': ('#005FEB', '#FFFFFF'),
    'graphite_solid': ('#33373D', '#FFFFFF'),
    'light': ('#FFFFFF', '#005FEB'),
    'light_graphite': ('#FFFFFF', '#33373D'),
}

src = open(os.path.join(HERE, 'src', 'default.svg'), encoding='utf-8').read()
GLYPH = [re.sub(r'\s*fill="white" style="[^"]*"', '', p) for p in re.findall(r'<path [^>]*/>', src)]
classic = open(os.path.join(HERE, 'src', 'classic.svg'), encoding='utf-8').read()
HEAD = '<svg width="652" height="652" viewBox="0 0 652 652" fill="none" xmlns="http://www.w3.org/2000/svg">'


def bg_svg(bg):
    if isinstance(bg, list):
        stops = ''.join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in bg)
        return (f'<defs><linearGradient id="bg" x1="308.992" y1="11.8545" x2="308.992" y2="652" gradientUnits="userSpaceOnUse">{stops}</linearGradient></defs>'
                '<rect width="652" height="652" fill="url(#bg)"/>')
    return f'<rect width="652" height="652" fill="{bg}"/>'


def glyph_svg(key):
    bg, color = VARIANTS[key]
    if color is None:  # прежний знак: всё из classic.svg, кроме белого фона
        return re.sub(r'<rect width="652" height="652" fill="white"[^>]*/>', '', classic.split('>', 1)[1].rsplit('</svg>', 1)[0])
    return ''.join(p.replace('/>', f' fill="{color}"/>') for p in GLYPH)


def svg(key, part):
    bg, _ = VARIANTS[key]
    body = {'full': bg_svg(bg) + glyph_svg(key), 'glyph': glyph_svg(key), 'bg': bg_svg(bg)}[part]
    return HEAD + body + '</svg>'


_cache = {}


def render(key, part, size=1024):
    k = (key, part)
    if k not in _cache:
        p = os.path.join(TMP, f'{key}-{part}.svg')
        open(p, 'w', encoding='utf-8').write(svg(key, part))
        out = p[:-4] + '.png'
        subprocess.run([INKSCAPE, p, '--export-type=png', f'--export-filename={out}', '-w', '1024', '-h', '1024'], check=True, capture_output=True)
        _cache[k] = Image.open(out).convert('RGBA')
    im = _cache[k]
    return im if size == 1024 else im.resize((size, size), Image.LANCZOS)


def glyph_crop(key):
    g = render(key, 'glyph')
    return g.crop(g.getbbox())


def old_glyph_box(path):
    """Где стоит знак в прежнем файле: синие точки (знак был синим на белом, чёрном или прозрачном)"""
    im = Image.open(path).convert('RGBA')
    px = im.load()
    w, h = im.size
    xs, ys = [], []
    step = max(1, min(w, h) // 400)
    for y in range(0, h, step):
        for x in range(0, w, step):
            r, g, b, a = px[x, y]
            if a > 128 and b > r + 60 and b > 120:
                xs.append(x)
                ys.append(y)
    return (min(xs), min(ys), max(xs) + 1, max(ys) + 1), (w, h)


def place_glyph(canvas, key, box):
    """Знак варианта в прямоугольник box (по высоте и ширине прежнего знака, по центру)"""
    g = glyph_crop(key)
    bw, bh = box[2] - box[0], box[3] - box[1]
    s = min(bw / g.width, bh / g.height)
    g = g.resize((max(1, round(g.width * s)), max(1, round(g.height * s))), Image.LANCZOS)
    canvas.alpha_composite(g, (round(box[0] + (bw - g.width) / 2), round(box[1] + (bh - g.height) / 2)))
    return canvas


def place_in_circle(canvas, key, radius):
    """Знак варианта по центру холста так, чтобы самая дальняя его точка была не дальше radius от центра"""
    g = glyph_crop(key)
    a = g.getchannel('A').load()
    cx, cy = g.width / 2, g.height / 2
    far = max(((x - cx) ** 2 + (y - cy) ** 2) ** 0.5 for y in range(0, g.height, 3) for x in range(0, g.width, 3) if a[x, y] > 40)
    s = radius / far
    g = g.resize((max(1, round(g.width * s)), max(1, round(g.height * s))), Image.LANCZOS)
    W, H = canvas.size
    canvas.alpha_composite(g, (round((W - g.width) / 2), round((H - g.height) / 2)))
    return canvas


def mask(size, shape):
    m = Image.new('L', (size, size), 0)
    d = ImageDraw.Draw(m)
    if shape == 'circle':
        d.ellipse((0, 0, size - 1, size - 1), fill=255)
    else:  # скруглённый квадрат, как значок iOS
        d.rounded_rectangle((0, 0, size - 1, size - 1), radius=round(size * 0.2237), fill=255)
    return m


def rounded(key, size):
    im = render(key, 'full', size)
    out = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    out.paste(im, (0, 0), mask(size, 'rounded'))
    return out


def save(im, path, flat=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if flat or path.lower().endswith('.jpg'):
        bgc = flat or (255, 255, 255)
        base = Image.new('RGB', im.size, bgc)
        base.paste(im, (0, 0), im)
        im = base
    if path.lower().endswith('.jpg'):
        im.save(path, quality=92)
    else:
        im.save(path, optimize=True)
    written.append(path)


written = []


def bak(path):
    for root in (WEB, FLUTTER):
        if path.startswith(root):
            name = 'AO Bible' if root == WEB else 'aobible-flutter'
            return os.path.join(BACKUP, name, os.path.relpath(path, root)).replace('\\', '/')
    raise ValueError(path)


def size_of(path):
    return Image.open(bak(path)).size


# ---- виды файлов ----

def full(key, path):  # квадрат без скругления (значки PWA, iOS, Play, ярлык Android)
    w, h = size_of(path)
    save(render(key, 'full', w), path, flat=(255, 255, 255) if path.endswith('.jpg') or 'AppIcon' in path else None)


def round_icon(key, path):  # круглый ярлык Android: круг фона, знак — где был прежний
    w, _ = size_of(path)
    box, _ = old_glyph_box(bak(path))
    c = Image.new('RGBA', (w, w), (0, 0, 0, 0))
    c.paste(render(key, 'bg', w), (0, 0), mask(w, 'circle'))
    save(place_glyph(c, key, box), path)


def foreground(key, path):  # передний слой адаптивного значка: только знак, на прежнем месте
    w, h = size_of(path)
    # передний слой рисуется в средних 72 dp из 108; маска — круг в них же, безопасная зона — круг 66 dp
    save(place_in_circle(Image.new('RGBA', (w, h), (0, 0, 0, 0)), key, w * 0.445), path)


def background(key, path):
    w, h = size_of(path)
    save(render(key, 'bg', w).resize((w, h)), path)


def maskable(key, path):  # PWA maskable: фон во весь квадрат, знак в безопасной зоне, как был
    w, _ = size_of(path)
    save(place_in_circle(render(key, 'bg', w).copy(), key, w * 0.40), path)  # безопасная зона maskable — круг 80 %


def splash(key, path, dark):  # заставка: прежний знак был на белом/чёрном — теперь скруглённый значок того же размера
    im = Image.open(bak(path))
    w, h = im.size
    box, _ = old_glyph_box(bak(path))
    side = round(max(box[2] - box[0], box[3] - box[1]) * 1.3)
    c = Image.new('RGBA', (w, h), (18, 18, 18, 255) if dark else (255, 255, 255, 255))
    cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
    c.alpha_composite(rounded(key, side), (round(cx - side / 2), round(cy - side / 2)))
    if im.mode != 'RGBA':
        c = c.convert(im.mode)
    save(c, path)


def staging(key, path):  # тестовая версия сайта: значок с красной полосой «ТЕСТ»
    w, h = size_of(path)
    old = Image.open(bak(path)).convert('RGB')
    px = old.load()
    rows = [y for y in range(h) if (lambda p: p[0] > 180 and p[1] < 120 and p[2] < 110)(px[w // 2 - w // 4, y])]
    base = render(key, 'full', w).copy()
    if 'maskable' in path:
        base = place_in_circle(render(key, 'bg', w).copy(), key, w * 0.40)
    if rows:
        y0, y1 = min(rows), max(rows) + 1
        d = ImageDraw.Draw(base)
        d.rectangle((0, y0, w, y1), fill=(224, 83, 59, 255))
        fs = round((y1 - y0) * 0.62)
        try:
            font = ImageFont.truetype('C:/Windows/Fonts/arialbd.ttf', fs)
        except OSError:
            font = ImageFont.load_default()
        tw = d.textlength('ТЕСТ', font=font)
        d.text(((w - tw) / 2, y0 + (y1 - y0 - fs) / 2 - fs * 0.08), 'ТЕСТ', font=font, fill=(255, 255, 255, 255))
    save(base, path, flat=(255, 255, 255))


def ico(key, path):
    im = render(key, 'full', 256)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    im.save(path, sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    written.append(path)


def feature(key, path):  # графика Play 1024×500: прежний значок (белый квадрат слева, до надписи «Колос») → новый
    from PIL import ImageFilter
    im = Image.open(bak(path)).convert('RGBA')
    px = im.load()
    w, h = im.size
    xs, ys = [], []
    for y in range(h):
        run = best = 0
        start = bs = 0
        for x in range(round(w * 0.3)):
            r, g, b, a = px[x, y]
            if r > 240 and g > 240 and b > 240:
                if run == 0:
                    start = x
                run += 1
                if run > best:
                    best, bs = run, start
            else:
                run = 0
        if best >= 70:  # у значка — сплошные белые строки; у надписей и плашек таких нет
            xs += [bs, bs + best]
            ys.append(y)
    x0, y0, x1, y1 = min(xs), min(ys), max(xs), max(ys) + 1
    side = max(x1 - x0, y1 - y0)
    # закрыть прежний белый квадрат фоном: столбец слева от него, растянутый вправо (фон — вертикальный градиент)
    col = im.crop((x0 - 8, y0 - 4, x0 - 7, y0 + side + 4))
    im.paste(col.resize((side + 8, side + 8)), (x0 - 4, y0 - 4))
    shadow = Image.new('RGBA', (side + 60, side + 60), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((30, 38, side + 30, side + 38), radius=round(side * 0.2237), fill=(0, 20, 80, 80))
    im.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(10)), (x0 - 30, y0 - 30))
    ring = Image.new('RGBA', (side + 6, side + 6), (0, 0, 0, 0))
    ImageDraw.Draw(ring).rounded_rectangle((0, 0, side + 5, side + 5), radius=round((side + 6) * 0.2237), fill=(255, 255, 255, 120))
    im.alpha_composite(ring, (x0 - 3, y0 - 3))
    im.alpha_composite(rounded(key, side), (x0, y0))
    save(im.convert('RGB'), path)


def stat_icon(path):  # значок уведомлений Android: белый знак, вектор
    ds = [re.search(r' d="([^"]+)"', p).group(1) for p in GLYPH]
    paths = ''.join('\n    <path android:fillColor="#FFFFFFFF" android:pathData="' + d + '" />' for d in ds)
    xml = ('<?xml version="1.0" encoding="utf-8"?>\n'
           '<!-- Значок уведомлений (напоминание о плане чтения): знак «Колоса» — книга с крестом и колосом. Белый на прозрачном — так требует Android.\n'
           '     Сделан tool/icons/gen_icons.py из tool/icons/src/default.svg -->\n'
           '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
           '    android:width="24dp"\n    android:height="24dp"\n    android:viewportWidth="652"\n    android:viewportHeight="652">'
           + paths + '\n</vector>\n')
    open(path, 'w', encoding='utf-8', newline='\n').write(xml)
    written.append(path)


def run():
    D = 'default'
    # ---- сайт ----
    open(f'{WEB}/public/icons/icon.svg', 'w', encoding='utf-8', newline='\n').write(svg(D, 'full') + '\n')
    open(f'{WEB}/public/icons-staging/icon.svg', 'w', encoding='utf-8', newline='\n').write(svg(D, 'full') + '\n')
    for n in ['icon-64.png', 'icon-192.png', 'icon-512.png', 'apple-touch-icon.png']:
        full(D, f'{WEB}/public/icons/{n}')
        staging(D, f'{WEB}/public/icons-staging/{n}')
    maskable(D, f'{WEB}/public/icons/icon-maskable-512.png')
    staging(D, f'{WEB}/public/icons-staging/icon-maskable-512.png')
    full(D, f'{WEB}/public/icons/logo-264.jpg')
    full(D, f'{WEB}/data-src/play/icon-512.png')
    feature(D, f'{WEB}/data-src/play/feature-1024x500.png')
    # исходники старого приложения (Capacitor) и его ресурсы Android
    full(D, f'{WEB}/assets/icon-only.png')
    full(D, f'{WEB}/assets/logo-src.png')
    foreground(D, f'{WEB}/assets/icon-foreground.png')
    background(D, f'{WEB}/assets/icon-background.png')
    splash(D, f'{WEB}/assets/splash.png', dark=False)
    splash(D, f'{WEB}/assets/splash-dark.png', dark=True)
    res = f'{WEB}/android/app/src/main/res'
    for d in sorted(os.listdir(res)):
        for f in ('splash.png',):
            p = f'{res}/{d}/{f}'
            if os.path.exists(p):
                splash(D, p, dark='night' in d)
    android_mipmaps(res, D, '')
    # ---- Flutter: Android ----
    res = f'{FLUTTER}/android/app/src/main/res'
    for key in VARIANTS:
        android_mipmaps(res, key, '' if key == D else '_' + key)
    stat_icon(f'{res}/drawable/ic_stat_aob.xml')
    # ---- Flutter: значок внутри приложения, Windows, оболочка iOS ----
    full(D, f'{FLUTTER}/assets/brand/logo.jpg')
    for key in VARIANTS:  # картинки для выбора значка в настройках
        save(rounded(key, 192), f'{FLUTTER}/assets/brand/icons/{key}.png')
    ico(D, f'{FLUTTER}/windows/runner/resources/app_icon.ico')
    appicon = f'{FLUTTER}/ios/Runner/Assets.xcassets/AppIcon.appiconset'
    for f in os.listdir(appicon):
        if f.endswith('.png'):
            full(D, f'{appicon}/{f}')
    # ---- Swift (iPhone) ----
    xc = f'{FLUTTER}/swift/Kolos/Assets.xcassets'
    full(D, f'{xc}/AppIcon.appiconset/icon-1024.png')
    for n in ['logo@1x.png', 'logo@2x.png', 'logo@3x.png']:
        full(D, f'{xc}/Logo.imageset/{n}')
    for key in VARIANTS:
        name = ios_name(key)
        if key != D:  # другие значки приложения (setAlternateIconName)
            d = f'{xc}/{name}.appiconset'
            os.makedirs(d, exist_ok=True)
            save(render(key, 'full', 1024), f'{d}/icon-1024.png', flat=(255, 255, 255))
            open(f'{d}/Contents.json', 'w', newline='\n').write(
                '{\n  "images" : [\n    {\n      "filename" : "icon-1024.png",\n      "idiom" : "universal",\n      "platform" : "ios",\n      "size" : "1024x1024"\n    }\n  ],\n  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n')
        d = f'{xc}/Preview{name}.imageset'  # картинка для выбора в настройках
        os.makedirs(d, exist_ok=True)
        save(rounded(key, 180), f'{d}/preview.png')
        open(f'{d}/Contents.json', 'w', newline='\n').write(
            '{\n  "images" : [\n    {\n      "filename" : "preview.png",\n      "idiom" : "universal"\n    }\n  ],\n  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n')


def ios_name(key):
    return 'AppIcon' + ''.join(p.capitalize() for p in key.split('_')) if key != 'default' else 'AppIcon'


def android_mipmaps(res, key, suffix):
    """ic_launcher(+_round, _foreground, _background) во всех плотностях; для вариантов — с суффиксом и своим adaptive-icon"""
    for d in sorted(os.listdir(res)):
        if not d.startswith('mipmap-') or d.startswith('mipmap-anydpi'):
            continue
        for kind in ('', '_round', '_foreground', '_background'):
            base = f'{res}/{d}/ic_launcher{kind}.png'
            if not os.path.exists(bak(base)):
                continue
            out = f'{res}/{d}/ic_launcher{kind}{suffix}.png'
            _bak_alias[out] = bak(base)
            {'': full, '_round': round_icon, '_foreground': foreground, '_background': background}[kind](key, out)
    if suffix:
        any_ = f'{res}/mipmap-anydpi-v26'
        for r in ('', '_round'):
            open(f'{any_}/ic_launcher{r}{suffix}.xml', 'w', encoding='utf-8', newline='\n').write(
                '<?xml version="1.0" encoding="utf-8"?>\n<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
                f'    <background>\n        <inset android:drawable="@mipmap/ic_launcher_background{suffix}" android:inset="16.7%" />\n    </background>\n'
                f'    <foreground>\n        <inset android:drawable="@mipmap/ic_launcher_foreground{suffix}" android:inset="16.7%" />\n    </foreground>\n</adaptive-icon>\n')


# файлы вариантов Android берут размер и место знака у основного прежнего файла
_bak_alias = {}
_orig_bak = bak


def bak(path):  # noqa: F811
    return _bak_alias.get(path) or _orig_bak(path)


if __name__ == '__main__':
    run()
    shutil.rmtree(TMP, ignore_errors=True)
    print(len(written), 'файлов')
