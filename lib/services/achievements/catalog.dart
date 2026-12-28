/// Stable enum names are persisted, labels can change independently.
enum Milestone {
  days,
  episodes,
  morning,
  sunset,
  weekend,
  offline,
  together,
  returnVisit,
  doubleBill,
  collection,
}

enum PrizeKind { medal, emblem, trophy }

enum Insignia {
  ticket,
  star,
  fox,
  blossom,
  crown,
  dawn,
  moon,
  compass,
  summit,
  planet,
  cloud,
  lantern,
  twin,
  kite,
  cup,
  wave,
  reel,
  diamond,
  sprout,
  comet,
}

enum Prize {
  premiere(
    Milestone.days,
    1,
    PrizeKind.emblem,
    Insignia.ticket,
    0xff5ee9df,
    'Butaca 01',
    'Seat 01',
  ),
  seed(
    Milestone.days,
    3,
    PrizeKind.medal,
    Insignia.sprout,
    0xff9fea90,
    'Brote de jade',
    'Jade sprout',
  ),
  lantern(
    Milestone.days,
    7,
    PrizeKind.emblem,
    Insignia.lantern,
    0xffff9d66,
    'Farol de barrio',
    'Corner lantern',
  ),
  orbit(
    Milestone.days,
    30,
    PrizeKind.medal,
    Insignia.planet,
    0xffbb9bff,
    'Órbita de Eri',
    'Eri’s orbit',
  ),
  resident(
    Milestone.days,
    100,
    PrizeKind.trophy,
    Insignia.fox,
    0xffffbb61,
    'Guardián del cine',
    'Cinema guardian',
  ),
  pilot(
    Milestone.episodes,
    1,
    PrizeKind.medal,
    Insignia.star,
    0xffffcd63,
    'Primer destello',
    'First spark',
  ),
  trio(
    Milestone.episodes,
    3,
    PrizeKind.emblem,
    Insignia.kite,
    0xff75d3ff,
    'Regla de tres',
    'Rule of three',
  ),
  reel(
    Milestone.episodes,
    12,
    PrizeKind.trophy,
    Insignia.reel,
    0xffff8764,
    'Un arco completo',
    'One full arc',
  ),
  encore(
    Milestone.episodes,
    24,
    PrizeKind.medal,
    Insignia.wave,
    0xff53ded4,
    'Segunda ola',
    'Second wave',
  ),
  festival(
    Milestone.episodes,
    50,
    PrizeKind.emblem,
    Insignia.blossom,
    0xffff96bd,
    'Festival sakura',
    'Sakura festival',
  ),
  hundred(
    Milestone.episodes,
    100,
    PrizeKind.trophy,
    Insignia.crown,
    0xffffd778,
    'Corona de cien',
    'Crown of a hundred',
  ),
  meteor(
    Milestone.episodes,
    365,
    PrizeKind.medal,
    Insignia.comet,
    0xffa393ff,
    'Lluvia de estrellas',
    'Meteor shower',
  ),
  thousand(
    Milestone.episodes,
    1000,
    PrizeKind.trophy,
    Insignia.summit,
    0xffa9edff,
    'Cima de los mil',
    'Peak of a thousand',
  ),
  matinee(
    Milestone.morning,
    1,
    PrizeKind.medal,
    Insignia.dawn,
    0xffffb267,
    'Función matinal',
    'Early show',
  ),
  twilight(
    Milestone.sunset,
    3,
    PrizeKind.emblem,
    Insignia.moon,
    0xffbf9bff,
    'Hora violeta',
    'Violet hour',
  ),
  sunday(
    Milestone.weekend,
    5,
    PrizeKind.medal,
    Insignia.cup,
    0xfff4ad87,
    'Café de domingo',
    'Weekend brew',
  ),
  journey(
    Milestone.offline,
    1,
    PrizeKind.emblem,
    Insignia.compass,
    0xff71b9ff,
    'Sin cobertura',
    'Off the grid',
  ),
  voyage(
    Milestone.offline,
    10,
    PrizeKind.trophy,
    Insignia.cloud,
    0xff73eae9,
    'Islas flotantes',
    'Floating islands',
  ),
  room(
    Milestone.together,
    1,
    PrizeKind.emblem,
    Insignia.twin,
    0xffff8ba3,
    'Butacas vecinas',
    'Side by side',
  ),
  bookmark(
    Milestone.returnVisit,
    1,
    PrizeKind.medal,
    Insignia.lantern,
    0xfff2a4ff,
    'Continuará…',
    'To be continued…',
  ),
  doubleBill(
    Milestone.doubleBill,
    2,
    PrizeKind.emblem,
    Insignia.reel,
    0xff8fe197,
    'Función doble',
    'Double feature',
  ),
  curator(
    Milestone.collection,
    12,
    PrizeKind.trophy,
    Insignia.diamond,
    0xffffda84,
    'Curador de sueños',
    'Dream curator',
  );

  const Prize(
    this.metric,
    this.goal,
    this.kind,
    this.symbol,
    this.tint,
    this.es,
    this.en,
  );
  final Milestone metric;
  final int goal, tint;
  final PrizeKind kind;
  final Insignia symbol;
  final String es, en;
  String label(bool spanish) => spanish ? es : en;
  String hint(bool spanish) {
    String t(String a, String b) => spanish ? a : b;
    return switch (metric) {
      Milestone.days =>
        goal == 1
            ? t('Abre Eri por primera vez.', 'Open Eri for the first time.')
            : t(
                'Usa Eri en $goal días distintos.',
                'Use Eri on $goal different days.',
              ),
      Milestone.episodes =>
        goal == 1
            ? t('Ve tu primer episodio.', 'Watch your first episode.')
            : t(
                'Ve $goal episodios distintos.',
                'Watch $goal different episodes.',
              ),
      Milestone.morning => t(
        'Completa un episodio entre las 6 y las 10 de la mañana.',
        'Complete an episode between 6 and 10 am.',
      ),
      Milestone.sunset => t(
        'Completa tres episodios entre las 18 y las 21 h.',
        'Complete three episodes between 6 and 9 pm.',
      ),
      Milestone.weekend => t(
        'Completa cinco episodios en sábado o domingo.',
        'Complete five episodes on weekends.',
      ),
      Milestone.offline =>
        goal == 1
            ? t(
                'Ve un episodio desde Descargas.',
                'Watch one episode from Downloads.',
              )
            : t(
                'Ve $goal episodios desde Descargas.',
                'Watch $goal episodes from Downloads.',
              ),
      Milestone.together => t(
        'Ve un episodio en una sala sincronizada.',
        'Watch an episode in a synced room.',
      ),
      Milestone.returnVisit => t(
        'Empieza un episodio y termínalo otro día.',
        'Start an episode and finish it on another day.',
      ),
      Milestone.doubleBill => t(
        'Completa dos episodios en un mismo día.',
        'Complete two episodes on the same day.',
      ),
      Milestone.collection => t(
        'Consigue otras doce piezas de la colección.',
        'Earn twelve other pieces.',
      ),
    };
  }
}

enum Scenery {
  tide('Marea lunar', 'Moon tide', Prize.premiere, 0xff54dbdc),
  bloom('Cerezos', 'Cherry grove', Prize.pilot, 0xffff90b9),
  ridge('Cordillera', 'Highlands', Prize.seed, 0xff8ee2a5),
  sunset('Cielo de ámbar', 'Amber sky', Prize.reel, 0xffffbe63),
  cosmos('Vía violeta', 'Violet galaxy', Prize.curator, 0xffbc9bff);

  const Scenery(this.es, this.en, this.requiresPrize, this.tint);
  final String es, en;
  final Prize requiresPrize;
  final int tint;
  String label(bool spanish) => spanish ? es : en;
}
