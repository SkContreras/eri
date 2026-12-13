// Sameeri • Atardecer. Original 19-second animation and synthesized score.
// No external art, recordings, samples, fonts or network access are used.
// Rebuild on a little-endian system with tools/store-sample/render.sh.
#include <cairo.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <initializer_list>

namespace {
constexpr int width = 960, height = 540, rate = 24, seconds = 19, hz = 48000;
constexpr double pi = 3.141592653589793;
cairo_t* c;
struct Point {
  double x, y;
};
struct Color {
  double r, g, b;
  Color(unsigned rgb)
      : r((rgb >> 16) / 255.0),
        g(((rgb >> 8) & 255) / 255.0),
        b((rgb & 255) / 255.0) {}
  Color(double r, double g, double b) : r(r), g(g), b(b) {}
};
Color mix(Color a, Color b, double t) {
  return {a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t};
}
double smooth(double x) {
  x = std::clamp(x, 0.0, 1.0);
  return x * x * (3 - 2 * x);
}
double jitter(int i) {
  const double seed = std::sin(i * 17.19 + 2.73) * 7383.71;
  return seed - std::floor(seed);
}
void paint(Color color, double alpha = 1) {
  cairo_set_source_rgba(c, color.r, color.g, color.b, alpha);
}
void rect(double x, double y, double w, double h) {
  cairo_rectangle(c, x, y, w, h);
  cairo_fill(c);
}
void disk(double x, double y, double r) {
  cairo_arc(c, x, y, r, 0, 2 * pi);
  cairo_fill(c);
}
void polygon(std::initializer_list<Point> points) {
  cairo_new_path(c);
  for (auto p : points) cairo_line_to(c, p.x, p.y);
  cairo_close_path(c);
  cairo_fill(c);
}
void gradient(double y, double end, Color top, Color bottom) {
  auto g = cairo_pattern_create_linear(0, y, 0, end);
  cairo_pattern_add_color_stop_rgb(g, 0, top.r, top.g, top.b);
  cairo_pattern_add_color_stop_rgb(g, 1, bottom.r, bottom.g, bottom.b);
  cairo_set_source(c, g);
  cairo_pattern_destroy(g);
}
void glow(double x, double y, double r, Color col, double alpha) {
  auto g = cairo_pattern_create_radial(x, y, 0, x, y, r);
  cairo_pattern_add_color_stop_rgba(g, 0, col.r, col.g, col.b, alpha);
  cairo_pattern_add_color_stop_rgba(g, 1, col.r, col.g, col.b, 0);
  cairo_set_source(c, g);
  disk(x, y, r);
  cairo_pattern_destroy(g);
}
void sky(double t, double night) {
  gradient(0, 330, mix(0x565899, 0x101437, night),
           mix(0xffbd8c, 0x9e6ca0, night));
  rect(0, 0, width, 340);
  for (int i = 0; i < 106; ++i) {
    double x = 975 * jitter(8 * i) - .8 * t, y = 240 * jitter(i * 41);
    double phase = .5 + .5 * std::sin(t * 2.1 + i);
    paint(0xfff8e6, night * (.44 + phase * .54));
    double r = .4 + jitter(2 * i);
    disk(x, y, r);
    if (i % 11 == 0) {
      rect(x - r * 3, y - .4, r * 6, .8);
      rect(x - .4, y - r * 4, .8, r * 8);
    }
  }
  double x = 640 - t * 4, y = 154 + 13 * t;
  glow(x, y, 232, 0xff9582, .95 * (1 - night));
  for (int i = 3; i > 0; --i) {
    paint(0xffffbb, .085 * (1 - night));
    disk(x, y, 48 + i * 14);
  }
  paint(0xfff1bf);
  disk(x, y, 49);
  double mx = 220 - t, my = 287 - 11 * t;
  glow(mx, my, 92, 0xffdfeb, night * .32);
  paint(0xfff8e8, night);
  disk(mx, my, 23);
  for (int i = 0; i < 9; ++i) {
    x = std::fmod(127 * i + 2.2 * t, 1250.) - 150;
    y = 62 + jitter(i + 2) * 140;
    paint(mix(0xffc4b0, 0x8371bd, night), .30);
    polygon({{x, y},
             {x + 18, y - 4},
             {x + 55, y - 5},
             {x + 72, y - 13},
             {x + 97, y - 15},
             {x + 119, y - 10},
             {x + 126, y - 5},
             {x + 166, y - 3},
             {x + 190, y}});
    rect(x + 34, y + 6, 96, 1.5);
  }
  if (t > 14 && t < 15.6) {
    double u = (t - 14) / 1.6, sx = 630 - 370 * u,
           sy = 6 + 114 * u + 21 * u * u;
    for (int j = 0; j < 58; ++j) {
      paint(0xffcfaf, (1 - j / 59.) * std::sin(u * pi));
      disk(sx + 1.8 * j, sy - .7 * j, 1.6 - .022 * j);
    }
  }
}
void mountains(double t, double night) {
  for (int i = 0; i < 3; ++i) {
    double shift = t * (1.7 + 1.9 * i);
    double last = 0;
    for (int k = -1; k < 18; ++k) {
      double x = k * 94 - shift;
      double y =
          199 + 42 * i + jitter(k + i * 81) * 61 + 28 * std::cos(k * 1.91 + i);
      if (k >= 0) {
        double peak = std::min(last, y) - 19 - 32 * jitter(k * 3 + 1);
        Color base = mix(0xb26c90, 0x413965, i * .43 + night * .13);
        paint(mix(base, 0x282958, night * .42));
        polygon(
            {{x - 95, last}, {x - 47, peak}, {x, y}, {x, 355}, {x - 95, 355}});
        paint(mix(0xffb295, 0x9285bb, night), .38 - .10 * i);
        polygon({{x - 47, peak},
                 {x - 16, peak + .67 * (y - peak)},
                 {x - 32, peak + 15},
                 {x - 27, peak + 28},
                 {x - 41, peak + 16}});
      }
      last = y;
    }
  }
}
void tree(double x, double y, double h, Color color) {
  paint(color);
  rect(x - h * .027, y - h * .7, h * .054, h * .73);
  for (int j = 0; j < 4; ++j) {
    double r = h * (.09 + j * .032), tip = y - h * (1 - j * .16);
    polygon({{x, tip},
             {x + r, tip + h * .36},
             {x, tip + h * .32},
             {x - r, tip + h * .36}});
  }
}
void water(double t, double night) {
  gradient(323, 520, mix(0xe69a9d, 0x7769aa, night),
           mix(0x715987, 0x262750, night));
  rect(0, 323, width, 220);
  for (int i = 0; i < 300; ++i) {
    double x = jitter(i + 750) * 975 + 5 * std::sin(t + i);
    double y = 323 + 166 * jitter(5 * i) + 1.1 * std::sin(2 * t + i);
    paint(0xffeddd, .04 + .25 * jitter(i));
    rect(x, y, 3 + 33 * jitter(i + 3), 1.2);
  }
  for (int i = 0; i < 32; ++i) {
    double d = .6 + .42 * std::cos(t * 2.4 + i * 1.8);
    double x = -33 * d + std::sin(i) * 12;
    paint(0xffedbd, d * .72 * (1 - smooth((t - 3) / 6)));
    rect(640 - 4 * t + x, 325 + i * 4.3, d * 63, 2.3);
    paint(0xffefef, d * .61 * smooth((t - 10) / 6));
    rect(220 - t + x, 325 + i * 4.3, d * 54, 2.1);
  }
  for (int i = 0; i < 115; ++i) {
    double x = i * 10 - t * 7, bank = 326 + 3 * std::sin(x * .02);
    double h = 12 + 27 * jitter(i);
    tree(x, bank, h, mix(0x483b68, 0x202246, night));
    tree(x, bank, -h * .65, mix(0x9a6b91, 0x4e4c84, night));
  }
}
void balloon(double x, double y, double scale, double t, double night) {
  cairo_save(c);
  cairo_translate(c, x, y);
  cairo_scale(c, scale, scale);
  cairo_rotate(c, .043 * std::sin(t * 1.4));
  paint(0x362447);
  polygon({{-12, 42}, {-10, 42}, {-7, 61}, {-9, 61}});
  polygon({{12, 42}, {10, 42}, {7, 61}, {9, 61}});
  for (int i = 0; i < 3; ++i) {
    double w = std::array<double, 3>{49, 31, 11}[i];
    cairo_move_to(c, 0, -52);
    cairo_curve_to(c, w * .7, -52, w, -28, w, -10);
    cairo_curve_to(c, w, 13, w * .37, 31, w * .23, 44);
    cairo_line_to(c, -w * .23, 44);
    cairo_curve_to(c, -w * .37, 31, -w, 13, -w, -10);
    cairo_curve_to(c, -w, -28, -w * .7, -52, 0, -52);
    gradient(-50, 42, i == 1 ? 0xffefd4 : 0xff9ab5,
             i == 1 ? 0xf7ad85 : 0xae386c);
    cairo_fill(c);
  }
  paint(0x4b2946);
  rect(-12, 42, 24, 5);
  polygon({{-11, 60}, {11, 60}, {8, 74}, {-8, 74}});
  paint(0xec8f61);
  rect(-12, 59, 24, 3);
  glow(0, 43, 23, 0xffbe62, night * .88 * (.7 + .3 * std::sin(t * 7)));
  cairo_restore(c);
}
void frame(double t) {
  const double night = smooth((t - 2) / 13);
  sky(t, night);
  mountains(t, night);
  water(t, night);
  balloon(112 + t * 30, 230 - t * 7 + 5 * std::cos(1.1 * t), .79 + .009 * t, t,
          night);
  balloon(742 + t * 5, 156 - t * 4 + 2 * std::sin(1.2 * t), .38, t + 1.5,
          night);
  const auto hill = [](double world) {
    return 434 - 53 * std::cos(world * .0069) + 8 * std::sin(world * .016);
  };
  const double camera = 12 * t;
  paint(0x242344);
  cairo_move_to(c, 0, height);
  for (int i = 0; i <= width; i += 4) cairo_line_to(c, i, hill(i + camera));
  cairo_line_to(c, width, height);
  cairo_fill(c);
  for (int i = 0; i < 44; ++i) {
    const double world = i * 31;
    if (world < 460 || world > 926)
      tree(world - camera, hill(world), 40 + jitter(i) * 81, 0x242344);
  }
  const double x = 862 - camera, y = hill(862) + 6;
  paint(0x3c2848);
  rect(x - 37, y - 18, 73, 68);
  rect(x + 18, y - 51, 10, 37);
  paint(0x16172e);
  polygon({{x - 51, y - 12}, {x, y - 60}, {x + 51, y - 12}});
  paint(0xffbf71);
  for (int j : {-1, 1}) {
    glow(x + j * 19, y + 1, 30, 0xffb34e, .27 + night * .28);
    paint(0xffce71);
    rect(x + j * 19 - 6, y - 6, 12, 15);
    paint(0x66384b);
    rect(x + j * 19 - 1, y - 6, 2, 15);
  }
  paint(0x11152c);
  polygon({{0, 458},
           {145, 482},
           {340, 533},
           {539, 512},
           {x - 50, y + 24},
           {x + 60, y + 20},
           {960, 415},
           {960, 540},
           {0, 540}});
  for (int i = 0; i < 24; ++i) {
    double world = i * 73;
    if (world < 290 || world > 1090)
      tree(world - 19 * t, 544, 80 + 154 * jitter(i + 5), 0x11152c);
  }
  for (int i = 0; i < 20; ++i) {
    double px = 960 * jitter(i + 9) + 9 * std::sin(t * 1.1 + i),
           py = 426 + 108 * jitter(i) - 12 * std::cos(t * .76 + i);
    double a = night * (.51 + .47 * std::sin(t * 2 + i));
    glow(px, py, 9, 0xffcc62, a * .5);
    paint(0xffe591, a);
    disk(px, py, 1.6);
  }
}
}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) return 1;
  auto audio = std::fopen(argv[1], "wb");
  if (!audio) return 2;
  // Two interlocking lines with a short attack and a soft bell decay.
  constexpr int notes[] = {62, 69, 74, 76, 78, 76, 74, 69, 59, 66, 71, 74, 78,
                           81, 78, 74, 55, 62, 67, 71, 74, 71, 69, 66, 57, 64,
                           69, 73, 76, 74, 69, 64, 62, 69, 74, 78, 81};
  for (int s = 0; s < hz * seconds; ++s) {
    double time = double(s) / hz, out = 0;
    for (int i = 0; i < 37; ++i) {
      double age = time - .24 - i * .47;
      if (age < 0 || age > 4) continue;
      double omega = 2 * pi * 440 * std::pow(2., (notes[i] - 69) / 12.) * age;
      double bell = std::sin(omega) + .18 * std::sin(2.01 * omega) +
                    .045 * std::sin(4.03 * omega);
      out += (.12 * bell + (i % 4 ? 0 : .07 * std::sin(omega * .5))) *
             smooth(age / .013) * std::exp(-1.98 * age);
    }
    auto value =
        static_cast<short>(32000 * out * smooth((seconds - time) / 1.33));
    std::fwrite(&value, sizeof(value), 1, audio);
  }
  std::fclose(audio);
  auto canvas = cairo_image_surface_create(CAIRO_FORMAT_RGB24, width, height);
  c = cairo_create(canvas);
  for (int n = 0; n < seconds * rate; ++n) {
    frame(double(n) / rate);
    cairo_surface_flush(canvas);
    if (std::fwrite(cairo_image_surface_get_data(canvas), width * height * 4, 1,
                    stdout) != 1)
      return 3;
  }
  cairo_destroy(c);
  cairo_surface_destroy(canvas);
}
