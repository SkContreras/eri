part of 'prize_art.dart';

// Only literal paths from the artwork below are cached. Paint and transforms
// stay local to the frame so a locked preview cannot tint the exported cover.
final _outlines = <String, Path>{};
Path _path(String data) =>
    _outlines.putIfAbsent(data, () => parseSvgPathData(data));

class _Enamel {
  _Enamel(this.c, this.locked);
  final Canvas c;
  final bool locked;
  static const ink = 0x101633,
      navy = 0x303560,
      pearl = 0xffefca,
      white = 0xfffefa,
      gold = 0xffda5c,
      honey = 0xff992e,
      brown = 0x9d4733,
      red = 0xff5053,
      wine = 0xac254b,
      rose = 0xff7ab6,
      pink = 0xffc1dc,
      plum = 0x7139a7,
      violet = 0xab83ff,
      lilac = 0xd9c8ff,
      ocean = 0x2462bd,
      blue = 0x49b6ff,
      sky = 0x92ebff,
      mint = 0x65ffcb,
      jade = 0x00b997,
      leaf = 0xbdf462,
      teal = 0x137582;
  Color color(int rgb) {
    if (!locked) return Color(0xff000000 | rgb);
    final v = ((rgb >> 16) * 3 + ((rgb >> 8) & 255) * 6 + (rgb & 255)) ~/ 10;
    return Color.lerp(
      const Color(0xff161d36),
      const Color(0xffb6c7db),
      v / 255,
    )!;
  }

  void path(Path shape, int fill, double edge) {
    c.drawPath(shape, _fill(color(fill)));
    if (edge > 0) c.drawPath(shape, _pen(color(ink), edge));
  }

  void p(String shape, int fill, [double edge = 3]) =>
      path(_path(shape), fill, edge);
  void f(String shape, int fill) => p(shape, fill, 0);
  void l(String shape, int stroke, [double width = 3]) =>
      c.drawPath(_path(shape), _pen(color(stroke), width));
  void o(double x, double y, double w, double h, int fill, [double edge = 3]) {
    final rect = Rect.fromCenter(center: Offset(x, y), width: w, height: h);
    c.drawOval(rect, _fill(color(fill)));
    if (edge > 0) c.drawOval(rect, _pen(color(ink), edge));
  }

  void d(double x, double y, double r, int fill) =>
      c.drawCircle(Offset(x, y), r, _fill(color(fill)));
  void box(
    double x,
    double y,
    double w,
    double h,
    double r,
    int fill, [
    double edge = 3,
  ]) {
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, y, w, h),
      Radius.circular(r),
    );
    c.drawRRect(rect, _fill(color(fill)));
    if (edge > 0) c.drawRRect(rect, _pen(color(ink), edge));
  }

  void star(
    double x,
    double y,
    double r, [
    int fill = white,
    int n = 4,
    double edge = 0,
  ]) => path(
    _star(n, r, r * (n == 4 ? .33 : .52)).shift(Offset(x, y)),
    fill,
    edge,
  );
  void rotate(
    double radians,
    void Function() paint, {
    double x = 40,
    double y = 40,
  }) {
    c.save();
    c.translate(x, y);
    c.rotate(radians);
    c.translate(-x, -y);
    paint();
    c.restore();
  }

  void mirror(void Function() paint) {
    paint();
    c.save();
    c.translate(80, 0);
    c.scale(-1, 1);
    paint();
    c.restore();
  }

  void draw(Insignia symbol) {
    switch (symbol) {
      case Insignia.ticket:
        _ticket();
      case Insignia.sprout:
        _sprout();
      case Insignia.lantern:
        _lantern();
      case Insignia.planet:
        _planet();
      case Insignia.fox:
        _fox();
      case Insignia.star:
        _firstSpark();
      case Insignia.kite:
        _kite();
      case Insignia.reel:
        _reel();
      case Insignia.wave:
        _wave();
      case Insignia.blossom:
        _blossom();
      case Insignia.crown:
        _crown();
      case Insignia.comet:
        _comet();
      case Insignia.summit:
        _summit();
      case Insignia.dawn:
        _dawn();
      case Insignia.moon:
        _moon();
      case Insignia.cup:
        _cup();
      case Insignia.compass:
        _compass();
      case Insignia.cloud:
        _cloud();
      case Insignia.twin:
        _twin();
      case Insignia.book:
        _book();
      case Insignia.clap:
        _clap();
      case Insignia.diamond:
        _diamond();
      case Insignia.rice:
        _rice();
      case Insignia.camera:
        _camera();
      case Insignia.ramen:
        _ramen();
      case Insignia.bento:
        _bento();
      case Insignia.dango:
        _dango();
      case Insignia.pancakes:
        _pancakes();
      case Insignia.plane:
        _plane();
      case Insignia.train:
        _train();
      case Insignia.headphones:
        _headphones();
      case Insignia.hourglass:
        _hourglass();
      case Insignia.cat:
        _cat();
      case Insignia.maple:
        _maple();
      case Insignia.bonsai:
        _bonsai();
      case Insignia.koi:
        _koi();
      case Insignia.helmet:
        _helmet();
      case Insignia.torii:
        _torii();
      case Insignia.calendar:
        _calendar();
      case Insignia.soda:
        _soda();
      case Insignia.letter:
        _letter();
      case Insignia.fan:
        _fan();
      case Insignia.brush:
        _brush();
      case Insignia.film:
        _film();
      case Insignia.rabbit:
        _rabbit();
      case Insignia.phoenix:
        _phoenix();
      case Insignia.lighthouse:
        _lighthouse();
      case Insignia.castle:
        _castle();
      case Insignia.butterfly:
        _butterfly();
      case Insignia.dragon:
        _dragon();
    }
  }

  void _ticket() {
    rotate(-.32, () {
      p('M9 20 H71 V32 Q57 40 71 48 V60 H9 V48 Q23 40 9 32Z', gold);
      f('M13 23 H67 V29 H13Z', pearl);
      f('M13 52 H67 V57 H13Z', honey);
      l('M52 22 V27 M52 33 V39 M52 45 V49 M52 54 V58', brown, 2.6);
      p('M28 29 L44 40 L28 51Z', red, 2.7);
      l('M58 33 V47', brown, 2);
    });
    star(19, 15, 6, mint);
  }

  void _sprout() {
    l('M40 52 Q37 37 48 26', ink, 8);
    l('M40 52 Q37 37 48 26', leaf, 4);
    p('M39 39 Q12 47 10 18 Q38 16 39 39Z', jade);
    f('M12 20 Q33 18 37 36 Q29 27 12 20', leaf);
    p('M41 32 Q43 7 68 10 Q68 37 41 32Z', leaf);
    f('M44 31 L64 15 Q60 32 44 31', jade);
    p('M17 54 L26 44 H54 L63 54 L40 73Z', mint);
    f('M19 54 H61 L40 71Z', teal);
    f('M32 54 L40 46 L49 54 L40 71Z', jade);
    f('M20 53 L27 46 H38 L32 53Z', white);
    star(60, 40, 6, gold);
  }

  void _lantern() {
    l('M40 59 V69 M35 70 L40 64 L45 70', gold, 3.6);
    box(28, 7, 24, 56, 4, navy);
    l('M32 10 H48 M33 59 H47', gold, 3);
    box(15, 14, 50, 42, 17, red);
    f('M20 46 Q41 56 62 35 Q62 54 43 54 Q25 56 20 46', wine);
    l('M18 28 H62 M18 42 H62', wine, 2.5);
    l('M23 23 Q26 18 34 18', pearl, 3.5);
    o(40, 35, 22, 32, pearl, 2);
    star(40, 35, 10, red);
  }

  void _planet() {
    rotate(-.42, () {
      o(40, 40, 73, 21, honey, 3);
      o(40, 39, 50, 50, violet);
      f('M17 42 Q41 52 59 25 Q72 56 42 62 Q25 63 17 42', plum);
      l('M25 27 Q38 30 51 21', lilac, 5);
      l('M22 35 Q32 38 41 34', pink, 3);
      p('M4 37 Q7 48 43 46 Q70 45 76 37 Q78 55 40 55 Q2 55 4 37Z', gold, 2.4);
      l('M15 47 Q23 50 34 50', white, 2);
    });
    star(59, 12, 7);
    star(15, 25, 4, sky);
    d(58, 60, 4, rose);
  }

  void _fox() {
    p(
      'M13 42 L9 9 Q22 10 32 21 Q40 18 48 21 Q58 10 71 9 L67 42 Q63 57 40 72 Q17 57 13 42Z',
      pearl,
    );
    mirror(() {
      f('M14 15 L29 24 L17 33Z', red);
      f('M15 44 L32 52 L36 63 L22 55Z', red);
      f('M17 31 Q29 34 36 47 Q21 46 17 31', ink);
      l('M24 30 L30 32', red, 2.7);
      l('M22 39 L29 43', gold, 2);
    });
    f('M40 21 L47 30 L40 42 L33 30Z', red);
    star(40, 30, 6, gold);
    p('M34 53 Q40 50 46 53 L40 59Z', ink, 1.5);
    l('M35 63 L40 60 L45 63', brown, 2);
  }

  void _firstSpark() {
    rotate(.17, () {
      star(40, 40, 34, gold, 5, 3.8);
      f('M40 40 L40 8 L48 26 L70 30Z', pearl);
      f('M40 40 L59 66 L40 56 L21 66Z M40 40 L10 30 L22 45 L21 66Z', honey);
      f('M40 40 L56 45 L59 66Z', red);
      star(40, 40, 12, white);
    });
    star(17, 14, 6, sky);
    star(65, 54, 5, white);
  }

  void _kite() {
    p('M5 33 L39 29 L63 9 L57 38 L73 46 L45 49 L30 71 L30 47Z', sky);
    f('M10 34 L39 31 L31 46Z', white);
    p('M30 46 L62 11 L44 48 L31 68Z', blue, 2);
    f('M32 48 L43 49 L32 66Z', ocean);
    p('M30 46 L70 46 L54 35Z', gold, 2.5);
    p('M14 34 L30 46 L17 56Z', violet, 2);
    star(26, 19, 6);
  }

  void _reel() {
    p(
      'M37 55 Q40 67 55 60 Q70 53 74 62 L73 67 Q64 62 55 69 Q36 77 24 59Z',
      red,
    );
    l('M39 66 L44 66 M50 65 L54 63 M60 61 L64 60', pearl, 2.6);
    o(37, 37, 57, 57, gold);
    o(37, 37, 48, 48, pearl, 2);
    for (var i = 0; i < 5; i++) {
      rotate(
        i * math.pi * .4,
        () {
          o(37, 22, 13, 13, navy, 2);
          d(35, 20, 2, violet);
        },
        x: 37,
        y: 37,
      );
    }
    o(37, 37, 10, 10, red, 2.5);
  }

  void _wave() {
    d(51, 29, 16, honey);
    d(49, 26, 12, gold);
    p(
      'M7 50 C26 53 16 7 48 12 Q67 13 65 33 Q45 19 44 41 Q43 58 72 51 Q46 80 17 60Z',
      blue,
    );
    f(
      'M10 51 C32 57 23 13 49 14 Q61 15 64 30 L56 24 L56 30 Q45 23 39 37 L37 30 Q32 47 21 51 L26 43Z',
      white,
    );
    f('M15 56 Q26 61 40 42 Q40 57 64 55 Q41 72 15 56', ocean);
    l('M28 59 Q35 59 39 55 M45 59 L53 58', sky, 3);
    d(17, 34, 3, white);
    d(57, 39, 4, sky);
    d(65, 43, 2, white);
  }

  void _blossom() {
    for (var i = 0; i < 5; i++) {
      rotate(i * math.pi * .4, () {
        p('M40 42 Q17 22 32 8 L40 14 L48 8 Q63 22 40 42Z', rose, 2.5);
        f('M40 35 Q28 20 33 12 L40 18 L47 12 Q52 20 40 35', pink);
        l('M40 35 V26', white, 2);
      });
    }
    o(40, 40, 17, 17, gold, 2.5);
    d(38, 38, 3, pearl);
  }

  void _crown() {
    p('M11 25 L27 36 L40 15 L53 36 L69 25 L59 59 H21Z', gold);
    f('M15 31 L30 48 L40 21 L50 48 L65 31 L58 53 H22Z', honey);
    p('M40 29 L50 41 L40 52 L30 41Z', red, 2.5);
    f('M40 32 V43 L33 41Z', pink);
    box(19, 52, 42, 10, 3, gold, 2.5);
    l('M25 56 H46', pearl, 3);
    o(11, 24, 10, 10, mint, 2);
    o(69, 24, 10, 10, mint, 2);
    star(40, 13, 10, white, 4, 2);
    d(55, 57, 2, red);
  }

  void _comet() {
    p('M11 57 Q9 25 69 9 Q54 15 63 24 L51 26 L57 30 Q44 36 43 55Z', violet);
    f('M15 50 Q24 24 58 15 L40 32 L52 27 L31 49Z', sky);
    rotate(.22, () => star(29, 49, 23, gold, 5, 3), x: 29, y: 49);
    star(29, 48, 10, white);
    star(57, 49, 9, rose);
    star(18, 21, 5);
    d(63, 39, 2, white);
  }

  void _summit() {
    o(48, 29, 39, 39, red);
    l('M14 29 H27 M60 36 H71', pearl, 3);
    p('M6 58 Q21 45 32 23 H46 Q57 44 74 58Z', ocean);
    f('M10 57 L34 27 L37 28 L29 46 L33 44 L28 57Z', blue);
    f('M33 24 H45 L56 42 L44 36 L43 43 L35 36 L22 43Z', white);
    l('M15 58 H66 M24 64 H45 M51 64 H56', sky, 3);
    star(23, 16, 6, gold);
  }

  void _dawn() {
    for (var i = -3; i <= 3; i++) {
      rotate(i * .46, () => l('M40 10 V17', gold, 4), y: 45);
    }
    o(40, 45, 43, 43, honey);
    o(40, 44, 33, 33, gold, 0);
    l('M30 38 Q32 32 39 32', pearl, 4);
    p('M7 46 Q25 41 40 46 Q56 51 73 46 L63 58 Q46 69 17 60Z', teal);
    l('M14 50 L41 51 M32 57 H54 M38 63 H44', mint, 3);
  }

  void _moon() {
    p('M48 9 C17 37 54 68 72 36 C74 71 27 79 14 49 Q4 15 48 9Z', gold);
    f('M39 13 Q18 38 45 59 Q16 52 19 33 Q21 19 39 13', pearl);
    d(26, 49, 4, honey);
    d(37, 57, 3, honey);
    star(54, 26, 15, white, 4, 2);
    star(47, 39, 5, pink);
    d(65, 14, 2, sky);
  }

  void _cup() {
    o(38, 60, 56, 12, honey);
    o(59, 41, 26, 25, pearl);
    o(59, 41, 13, 12, navy, 2);
    p('M12 30 H60 Q59 61 37 61 Q14 61 12 30Z', mint);
    f('M18 41 Q36 60 55 41 Q52 58 37 59 Q22 58 18 41', jade);
    o(36, 31, 48, 14, brown, 2.6);
    l('M21 31 Q36 23 50 31', honey, 2.5);
    l('M30 20 C20 13 34 12 30 6 M42 21 Q36 17 44 11', pearl, 3.5);
    star(35, 48, 8, white);
    d(23, 44, 2, white);
  }

  void _compass() {
    o(40, 12, 15, 14, gold);
    d(40, 12, 3, ink);
    o(40, 42, 57, 57, honey);
    o(40, 42, 47, 47, pearl, 2.7);
    for (var i = 0; i < 4; i++) {
      rotate(i * math.pi / 2, () => l('M40 20 V25', brown, 3), y: 42);
    }
    rotate(.63, () {
      p('M40 17 L50 42 L40 67 L30 42Z', blue, 2.6);
      f('M40 20 L48 42 H32Z', red);
      f('M40 22 V42 H33Z', rose);
      o(40, 42, 10, 10, gold, 2.4);
    }, y: 42);
  }

  void _cloud() {
    p('M10 39 L40 33 L70 39 L58 55 L51 55 L41 73 L26 55 L19 54Z', brown);
    f(
      'M20 43 L34 49 L41 68 L45 48 L63 43 L57 53 H50 L41 71 L27 53 H20Z',
      honey,
    );
    o(40, 39, 60, 17, leaf);
    f('M36 40 H48 L45 62 L40 69Z', sky);
    l('M41 43 V56', white, 2);
    box(29, 22, 6, 17, 1, brown, 2);
    p('M14 29 Q9 18 21 17 Q24 3 36 10 Q50 11 47 25 Q47 34 14 29Z', jade, 2.5);
    f('M17 24 Q17 19 24 19 Q25 10 36 13 L29 22Z', leaf);
    p('M46 31 Q44 24 52 23 Q57 12 65 23 Q73 23 70 31Z', white, 2);
    star(54, 11, 5, gold);
  }

  void _twin() {
    mirror(() {
      box(12, 27, 26, 25, 8, red);
      f('M15 34 Q16 26 34 30 L31 34Z', pink);
      box(10, 48, 29, 11, 4, wine, 2.5);
      box(7, 41, 9, 16, 4, honey, 2);
      box(17, 58, 16, 5, 1, navy, 2);
    });
    box(36, 42, 8, 15, 4, gold, 2);
    p('M40 31 C14 16 34 2 40 14 C46 2 66 16 40 31Z', rose, 2.5);
    d(34, 16, 2.5, white);
  }

  void _book() {
    rotate(-.19, () {
      box(17, 11, 46, 59, 7, plum);
      box(18, 53, 45, 14, 6, pearl, 2.5);
      l('M26 60 H59', honey, 2);
      p('M17 59 V18 Q17 10 26 10 H62 V53 H26 Q19 53 17 59Z', violet);
      l('M26 15 V48', lilac, 3);
      p('M41 53 H54 V72 L47 66 L41 72Z', red, 2);
      star(44, 32, 14, gold, 4, 2);
      star(44, 32, 6);
    });
  }

  void _clap() {
    box(13, 33, 54, 31, 5, navy);
    box(12, 30, 56, 10, 2, white, 2.5);
    f(
      'M16 31 H24 L31 39 H23Z M34 31 H42 L49 39 H41Z M52 31 H60 L66 39 H59Z',
      ink,
    );
    rotate(
      -.31,
      () {
        box(12, 20, 56, 11, 2, white, 2.5);
        f(
          'M24 21 H32 L25 30 H17Z M42 21 H50 L43 30 H35Z M60 21 H67 L60 30 H53Z',
          ink,
        );
      },
      x: 13,
      y: 30,
    );
    f('M28 44 L40 52 L28 60Z M42 44 L54 52 L42 60Z', leaf);
    d(17, 35, 2.5, gold);
  }

  void _diamond() {
    p('M7 32 L21 16 H59 L73 32 L40 69Z', sky);
    f('M10 33 H28 L40 66Z M70 33 H52 L40 66Z', ocean);
    f('M28 33 H52 L40 66Z', jade);
    f('M28 32 L40 17 L52 32Z', white);
    f('M11 31 L21 18 L27 31Z M52 31 L59 18 L69 31Z', mint);
    l('M9 32 H71 M21 18 L40 67 L59 18 M28 32 L40 17 L52 32', ink, 1.8);
    star(23, 27, 11);
    star(61, 49, 6, gold);
  }

  void _rice() {
    p(
      'M9 50 Q12 39 29 17 Q40 4 51 17 Q69 40 71 50 Q75 64 57 66 H23 Q6 64 9 50Z',
      white,
    );
    f('M11 52 Q40 63 69 51 Q72 65 54 64 H20 Q11 62 11 52', pearl);
    box(28, 43, 24, 23, 3, teal, 2.5);
    l('M33 47 V60 M38 47 V54', jade, 2.4);
    d(40, 30, 7, red);
    d(38, 28, 2, white);
    l('M21 43 L23 40 M56 39 L59 42 M25 34 L27 31', honey, 2.5);
  }

  void _camera() {
    o(26, 23, 29, 29, pearl);
    o(52, 24, 24, 24, gold);
    for (final x in [26.0, 52.0]) {
      for (var i = 0; i < 3; i++) {
        rotate(i * math.pi * 2 / 3, () => d(x, 17, 3.4, navy), x: x, y: 23);
      }
    }
    p('M51 43 L70 34 V62 L51 54Z', gold);
    box(11, 34, 45, 29, 5, red);
    f('M13 54 Q34 57 54 45 V58 L52 61 H15Z', wine);
    box(17, 39, 20, 9, 2, ink, 0);
    d(22, 43.5, 2.4, mint);
    d(30, 43.5, 2.4, honey);
    l('M19 55 H33', pearl, 2.6);
    star(45, 48, 7);
  }

  void _ramen() {
    l('M39 40 L54 8 M45 40 L67 11', ink, 6);
    l('M39 40 L54 8 M45 40 L67 11', gold, 3);
    o(40, 40, 63, 22, brown);
    o(30, 32, 23, 23, white, 2.5);
    d(31, 32, 7, honey);
    l('M42 38 Q44 30 49 36 T58 36 M16 41 Q21 36 27 41', gold, 3);
    box(26, 59, 28, 9, 3, pearl, 2);
    p('M8 39 Q39 48 72 39 Q65 64 40 64 Q15 64 8 39Z', red);
    l('M13 47 Q40 56 67 47', pearl, 3.5);
    l('M21 15 Q15 10 23 6 M33 15 Q28 10 34 6', sky, 2.7);
  }

  void _bento() {
    rotate(-.16, () {
      box(9, 18, 62, 49, 8, wine);
      box(9, 13, 62, 48, 7, red);
      box(14, 18, 28, 38, 5, white, 2.4);
      d(28, 36, 8, red);
      d(26, 33, 2.5, pink);
      box(46, 18, 19, 18, 3, jade, 2);
      d(53, 24, 5, leaf);
      d(60, 29, 4, leaf);
      box(46, 39, 19, 16, 3, gold, 2);
      l('M49 45 H61 M49 50 H61', honey, 2);
    });
  }

  void _dango() {
    rotate(.53, () {
      l('M40 13 V75', ink, 8);
      l('M40 14 V74', gold, 4);
      for (var i = 0; i < 3; i++) {
        final y = 18.0 + i * 20;
        o(40, y, 29, 24, [rose, pearl, leaf][i], 2.8);
        o(35, y - 4, 9, 5, white, 0);
        d(43, y + 1, 1.8, ink);
        d(35, y + 1, 1.8, ink);
      }
    });
    star(18, 25, 7, gold);
    star(60, 54, 6, white);
  }

  void _pancakes() {
    o(40, 59, 65, 17, sky);
    for (final y in [52.0, 42.0, 32.0]) {
      box(13, y - 8, 54, 17, 8, honey, 2.7);
      o(24, y + 3, 11, 3, pearl, 0);
    }
    o(40, 27, 53, 21, gold);
    p(
      'M23 29 Q26 19 51 22 Q61 24 59 32 L56 44 Q51 50 48 44 L47 35 H40 L38 41 Q34 44 31 37 L31 33Z',
      brown,
      2,
    );
    p('M29 21 L38 12 L53 17 L45 27Z', pearl, 2);
    star(61, 18, 6);
  }

  void _plane() {
    l('M10 52 Q10 66 22 65 Q33 64 30 55 Q26 48 22 54 Q18 64 40 68', sky, 2.8);
    p('M7 32 L71 10 L54 66 L37 49 L25 55 L24 40Z', white);
    f('M27 41 L66 14 L32 46 L27 53Z', ocean);
    f('M35 46 L68 14 L53 63Z', sky);
    l('M24 40 L69 12 L34 46 L41 53', ink, 2.5);
    star(24, 17, 7, gold);
    star(64, 45, 5, white);
  }

  void _train() {
    l('M22 71 L32 56 M58 71 L48 56 M22 66 H58', sky, 4);
    box(15, 10, 50, 50, 11, white);
    box(20, 21, 40, 19, 4, ocean, 2.6);
    f('M22 33 L33 23 H40 L24 38 H22Z M44 38 L56 23 H59 V30 L51 38Z', sky);
    l('M40 22 V38', ink, 2.5);
    l('M17 44 H63', red, 5);
    box(31, 14, 18, 4, 1, navy, 0);
    o(26, 52, 9, 9, gold, 2);
    o(54, 52, 9, 9, gold, 2);
    box(34, 50, 12, 4, 2, navy, 0);
  }

  void _headphones() {
    l('M13 48 V37 C13 2 67 2 67 37 V48', ink, 12);
    l('M13 48 V37 C13 2 67 2 67 37 V48', pink, 7);
    l('M17 24 Q22 14 36 12', white, 2.5);
    mirror(() {
      box(7, 38, 20, 23, 8, plum, 2.8);
      box(15, 33, 13, 33, 5, rose, 2.8);
      l('M19 39 V49', pearl, 2.5);
    });
    l('M35 43 V53 M41 34 V58 M47 42 V50', mint, 3.3);
  }

  void _hourglass() {
    p(
      'M19 14 H61 Q62 30 46 40 Q62 51 61 66 H19 Q18 51 34 40 Q18 29 19 14Z',
      sky,
    );
    f('M24 19 H53 L42 35 L42 45 L54 61 H25 L38 44 V35Z', white);
    f('M26 26 H54 L41 39 V52 L56 62 H24 L39 52 V39Z', honey);
    l('M30 27 H47 M34 59 L39 56', gold, 3);
    box(15, 8, 50, 10, 4, violet);
    box(15, 62, 50, 10, 4, violet);
    l('M22 11 H37 M22 65 H34', lilac, 2.5);
    star(58, 41, 7);
  }

  void _cat() {
    p(
      'M18 31 L18 10 L33 19 Q39 17 46 19 L61 10 L61 31 Q70 42 59 51 L63 67 H16 L20 50 Q9 42 18 31Z',
      pearl,
    );
    f('M21 16 L30 21 L21 26Z M58 16 L49 21 L58 26Z', rose);
    f('M31 21 Q39 18 46 21 L39 30Z', honey);
    l('M23 36 Q27 30 31 36 M46 36 Q50 30 54 36', ink, 3);
    l('M34 41 Q37 44 39 40 Q42 44 45 41', ink, 2);
    d(22, 41, 3, rose);
    d(55, 41, 3, rose);
    l('M21 50 Q39 56 55 50', red, 5);
    o(42, 61, 19, 20, gold, 2.4);
    star(42, 61, 7, brown);
    box(9, 35, 15, 26, 7, white, 2.8);
    l('M14 39 V43 M19 39 V43', honey, 2);
    star(65, 31, 7, gold);
  }

  void _maple() {
    rotate(.26, () {
      p(
        'M12 52 L18 47 L6 29 L22 33 L25 24 L32 33 L28 12 L35 17 L40 4 L46 17 L52 12 L48 33 L55 24 L58 33 L74 29 L62 47 L68 52 L49 54 L52 62 L40 56 L28 62 L30 54Z',
        red,
        2.5,
      );
      f('M40 9 V54 L23 36 L32 41 L34 32Z M42 54 L58 37 L70 32 L56 49Z', honey);
      l('M40 24 V71 M19 38 L40 52 L60 38', gold, 2.8);
    });
    star(16, 20, 6);
  }

  void _bonsai() {
    l('M39 54 Q57 40 33 35 Q19 28 43 19 M43 39 L60 32 M35 36 L17 36', ink, 10);
    l('M39 54 Q57 40 33 35 Q19 28 43 19 M43 39 L60 32 M35 36 L17 36', honey, 5);
    p('M17 54 H63 L56 67 H24Z', red);
    box(15, 50, 50, 8, 3, pearl, 2.5);
    p(
      'M8 38 Q6 30 15 29 Q22 18 32 30 Q37 30 36 38Z M46 34 Q44 25 53 24 Q65 17 69 26 Q75 28 72 34Z',
      jade,
      2.6,
    );
    p('M22 22 Q20 13 30 12 Q39 2 50 11 Q60 11 59 22Z', leaf, 2.6);
    l('M31 16 L40 12 M13 34 L23 30 M54 28 L62 26', mint, 2.6);
  }

  void _koi() {
    p('M48 43 Q50 56 68 52 Q65 61 57 62 Q51 73 39 72 L45 57 L34 50Z', red);
    p('M28 30 L11 32 Q14 46 26 45 M50 26 L66 20 Q67 34 54 39', honey);
    p('M53 57 Q14 50 22 23 Q25 7 41 9 Q59 11 54 31 Q48 45 53 57Z', white);
    f(
      'M25 20 Q34 4 50 16 Q45 31 33 31Z M27 37 Q32 33 38 36 L43 31 L51 36 L48 49 Q36 50 27 37',
      red,
    );
    d(28, 21, 3, ink);
    d(48, 18, 3, ink);
    l('M35 13 L38 13', pearl, 2);
    l('M12 51 Q16 58 30 61 M57 45 L66 41', sky, 3);
    d(13, 23, 3, sky);
  }

  void _helmet() {
    p(
      'M14 46 Q11 16 40 16 Q69 16 66 46 L73 56 L56 64 L48 53 L32 53 L24 64 L7 56Z',
      red,
    );
    l('M14 49 L25 53 M12 55 L22 59 M66 49 L55 53 M68 55 L58 59', wine, 3.4);
    p('M21 42 Q40 29 59 42 L55 60 L40 70 L25 60Z', navy);
    f('M25 45 L38 49 L34 53Z M55 45 L42 49 L46 53Z', sky);
    p('M40 36 Q12 35 9 11 Q27 30 40 28 Q53 30 71 11 Q68 35 40 36Z', gold, 2);
    p('M40 16 L51 29 L40 41 L29 29Z', honey, 2.5);
    star(40, 29, 8, white);
    l('M34 60 L40 57 L46 60', gold, 2.5);
  }

  void _torii() {
    d(40, 32, 26, gold);
    d(40, 30, 21, honey);
    p('M18 66 L21 21 H30 L28 66Z M62 66 L59 21 H50 L52 66Z', red);
    box(11, 34, 58, 7, 1, red, 2.5);
    p('M8 14 Q40 21 72 14 L65 25 Q40 29 15 25Z', red);
    l('M8 14 Q40 21 72 14', navy, 5);
    box(35, 22, 10, 13, 1, gold, 2);
    l('M18 63 H28 M52 63 H62', navy, 6);
    star(40, 52, 7, pearl);
  }

  void _calendar() {
    box(12, 14, 56, 49, 6, ocean);
    box(12, 14, 56, 44, 6, white);
    box(12, 13, 56, 15, 4, red, 2.6);
    mirror(() {
      box(23, 8, 7, 14, 3, pearl, 2.5);
    });
    for (var i = 0; i < 2; i++) {
      for (var j = 0; j < 3; j++) {
        d(23 + j * 10, 36 + i * 11, 3, j == 0 ? red : ocean);
      }
    }
    o(56, 51, 29, 29, mint, 2.7);
    l('M48 51 L54 57 L64 45', teal, 4);
  }

  void _soda() {
    l('M44 28 L52 10 L65 8', ink, 9);
    l('M44 28 L52 10 L65 8', rose, 4);
    p('M15 25 H65 L57 68 H23Z', mint);
    f('M19 37 Q29 27 40 36 T61 36 L56 66 H24Z', jade);
    box(12, 20, 56, 9, 4, white, 2.4);
    d(27, 39, 3, white);
    d(51, 58, 3, sky);
    o(40, 48, 22, 22, pearl, 2);
    star(40, 48, 10, honey, 5);
    o(24, 18, 17, 17, red, 2.6);
    d(21, 15, 2, white);
    l('M25 15 Q26 7 34 7', leaf, 2.7);
  }

  void _letter() {
    rotate(-.16, () {
      box(10, 20, 60, 42, 5, pearl);
      l('M13 59 L33 40 M67 59 L47 40', brown, 2.7);
      p('M12 23 Q11 20 17 20 H63 Q69 20 68 23 L40 46Z', white);
      o(40, 43, 21, 21, wine, 2.5);
      star(40, 43, 8, gold);
    });
    star(24, 14, 7, pink);
    star(55, 64, 6, sky);
  }

  void _fan() {
    p('M40 66 L5 35 Q40 -12 75 35Z', rose);
    f('M40 63 L8 35 L19 25Z M40 63 L29 18 L39 14Z M40 63 L50 17 L62 24Z', pink);
    l('M11 34 Q40 0 69 34', gold, 3);
    l(
      'M40 64 L7 35 M40 64 L22 39 M40 64 V35 M40 64 L58 39 M40 64 L73 35',
      brown,
      2.5,
    );
    p('M40 66 L22 50 Q40 36 58 50Z', pearl, 2);
    o(40, 64, 10, 10, gold, 2);
    star(40, 30, 11, white);
  }

  void _brush() {
    p('M20 28 Q7 44 17 56 Q30 77 58 59 Q36 63 30 54 Q18 45 36 28Z', jade);
    l('M17 42 Q15 52 28 60', mint, 3);
    rotate(.69, () {
      box(34, 3, 12, 42, 6, honey);
      l('M38 9 V29', pearl, 2.5);
      p('M33 41 H47 Q54 60 34 71 Q39 64 33 60 Q27 54 33 41Z', white);
      f('M32 54 Q38 58 48 52 Q46 59 36 68 Q39 61 32 54Z', teal);
      box(31, 32, 18, 12, 2, gold, 2.5);
    });
    d(19, 20, 4, rose);
    d(65, 44, 4, mint);
  }

  void _film() {
    rotate(-.28, () {
      box(12, 14, 56, 52, 5, navy);
      for (var j = 0; j < 5; j++) {
        box(16.0 + j * 10, 18, 6, 5, 1, white, 0);
        box(16.0 + j * 10, 57, 6, 5, 1, white, 0);
      }
      box(16, 26, 48, 28, 2, violet, 2);
      d(50, 35, 6, gold);
      f('M17 51 L30 34 L43 48 L52 41 L63 51 V53 H17Z', sky);
      f('M17 53 L33 42 L46 53Z', ocean);
    });
    star(18, 20, 7);
  }

  void _rabbit() {
    d(39, 39, 32, gold);
    d(48, 32, 27, navy);
    p(
      'M22 49 Q18 40 28 32 Q12 17 21 10 Q28 5 37 29 Q42 2 52 8 Q61 13 47 32 Q65 44 54 58 L26 57Z',
      white,
    );
    l('M24 15 L31 28 M49 14 L43 28', rose, 3);
    d(30, 41, 3, ink);
    d(47, 41, 3, ink);
    d(25, 46, 3, pink);
    d(52, 46, 3, pink);
    f('M35 45 H42 L38 49Z', wine);
    p(
      'M11 58 Q12 49 24 52 Q33 47 41 56 Q58 46 67 57 Q65 68 41 69 Q21 69 11 58',
      violet,
      2.5,
    );
    l('M20 57 Q24 55 28 58 M41 62 Q48 54 56 58', lilac, 3);
    star(60, 22, 8);
  }

  void _phoenix() {
    mirror(() {
      p(
        'M38 51 Q13 50 11 34 L19 36 Q6 25 9 10 Q15 20 26 23 Q40 30 38 51Z',
        red,
        2.5,
      );
      f('M13 21 Q24 28 33 32 L38 48 Q30 44 21 39 L28 39Z', gold);
      f('M19 47 Q28 55 34 53 L27 64 Q23 55 19 47', honey);
    });
    p(
      'M40 74 Q28 53 35 38 Q41 29 31 14 L40 19 L44 8 L45 20 L56 25 L45 29 Q40 34 47 44 Q54 55 40 74Z',
      gold,
      2.5,
    );
    f('M40 69 Q34 51 41 43 Q48 51 40 69', red);
    d(42, 23, 2, ink);
    star(40, 39, 7, white);
  }

  void _lighthouse() {
    f('M34 26 L6 16 L9 40 L34 33Z M46 26 L74 16 L71 40 L46 33Z', gold);
    p('M24 62 L31 32 H49 L56 62Z', white);
    f('M30 37 H49 L51 46 H28Z M26 52 H52 L54 61 H25Z', red);
    box(29, 20, 22, 14, 2, pearl, 2.5);
    l('M40 22 V31', honey, 4);
    p('M23 20 L40 8 L57 20Z', red);
    l('M24 33 H56', navy, 4);
    p('M9 57 Q17 52 27 58 T47 58 T70 58 Q62 69 40 69 Q20 69 9 57Z', blue, 2.3);
    l('M28 62 Q37 66 46 62', white, 2.2);
    star(61, 27, 6, white);
  }

  void _castle() {
    d(40, 32, 28, red);
    box(17, 43, 46, 22, 2, pearl);
    box(23, 30, 34, 17, 1, white);
    box(29, 19, 22, 15, 1, pearl);
    l('M40 8 V16', gold, 3);
    p(
      'M20 22 Q34 20 40 11 Q46 20 60 22 Q40 28 20 22Z M14 36 Q34 32 40 25 Q46 32 66 36 Q40 44 14 36Z M7 50 Q25 48 40 38 Q55 48 73 50 Q40 60 7 50Z',
      teal,
      2.4,
    );
    l('M21 37 Q40 41 59 37 M16 51 Q40 56 64 51', gold, 2);
    box(34, 55, 12, 11, 4, navy, 1.5);
    d(25, 60, 2, ink);
    d(55, 60, 2, ink);
  }

  void _butterfly() {
    mirror(() {
      p('M40 42 Q20 29 14 51 Q7 70 26 65 Q40 60 40 42Z', violet, 2.5);
      p('M40 44 Q38 19 9 13 Q2 44 30 45Z', sky);
      f('M36 41 L13 19 Q10 39 36 41', blue);
      f('M32 47 L18 53 L21 61Z', pink);
      d(20, 54, 4, white);
      d(19, 31, 4, mint);
      l('M38 36 Q37 21 31 19', gold, 2.5);
    });
    p('M40 26 L47 40 L40 61 L33 40Z', gold, 2.5);
    star(40, 40, 9);
  }

  void _dragon() {
    // A coiled jade dragon guarding a pearl.
    p(
      'M46 28 C73 26 72 69 40 70 Q17 71 9 47 Q16 54 24 53 L18 43 Q41 67 51 45 Q56 39 43 38Z',
      jade,
      2.8,
    );
    l('M57 40 Q63 61 35 65', leaf, 3.5);
    f('M55 26 L67 22 L64 32 L74 32 L68 44 L60 34Z', gold);
    p('M28 23 L25 7 L37 16 L44 4 L46 16 L61 8 L53 26Z', gold, 2);
    p(
      'M9 31 L22 29 Q29 12 49 19 L64 16 L55 27 L61 32 L44 33 L37 40 L17 41 L11 38Z',
      mint,
      2.7,
    );
    f('M40 21 L54 22 L44 29 L54 30 L41 32 L31 39 L17 39 L28 35Z', jade);
    f('M22 38 L27 46 L31 38Z M32 38 L35 43 L39 37Z', white);
    p('M26 25 L41 23 Q32 35 26 25Z', red, 2);
    d(15, 34, 2, ink);
    l('M18 40 Q8 42 8 52', gold, 2.3);
    o(39, 51, 13, 13, gold, 2);
    star(38, 50, 6);
    star(65, 50, 6);
  }
}
