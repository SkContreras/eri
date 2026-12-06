import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

const _background = Color(0xFF090D12);
const _panel = Color(0xCC151B22);
const _accent = Color(0xFFFF718D);
const _accentSecondary = Color(0xFF70D8D0);
const _text = Color(0xFFF5F4F2);
const _muted = Color(0xFFA0A5AB);

const _series = [
  _Series(
    title: 'Zom 100',
    cover:
        'https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx159831-cJUNqCqzuApc.png',
    episode: 'Episodio 06 · El trabajador de la muerte',
    remaining: '18 min restantes',
    progress: 0.64,
    genre: 'Acción · Comedia',
  ),
  _Series(
    title: 'Cyberpunk: Edgerunners',
    cover:
        'https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx120377-ayZPoxiWt4Li.jpg',
    episode: 'Episodio 08 · Quédate',
    remaining: '9 min restantes',
    progress: 0.82,
    genre: 'Ciencia ficción · Drama',
  ),
  _Series(
    title: 'Tsukimichi',
    cover:
        'https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx125206-O2MsOWdW1lVi.jpg',
    episode: 'Episodio 11 · La luna y el dragón',
    remaining: '22 min restantes',
    progress: 0.37,
    genre: 'Fantasía · Aventura',
  ),
];

class StreamingHome extends StatefulWidget {
  const StreamingHome({super.key});

  @override
  State<StreamingHome> createState() => _StreamingHomeState();
}

class _StreamingHomeState extends State<StreamingHome> {
  Timer? _previewTimer;
  bool _previewStarted = false;
  bool _isPlaying = false;
  bool _isMuted = true;

  @override
  void initState() {
    super.initState();
    _previewTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() {
        _previewStarted = true;
        _isPlaying = true;
      });
    });
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _background,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 1050;
          final horizontalPadding = compact ? 20.0 : 34.0;
          final heroHeight = (constraints.maxHeight * 0.4).clamp(300.0, 390.0);

          return SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                18,
                horizontalPadding,
                30,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildFeatured(heroHeight, compact),
                  const SizedBox(height: 23),
                  _buildSectionHeader('TU SESIÓN', 'Continuar viendo'),
                  const SizedBox(height: 11),
                  _buildContinueRow(compact),
                  const SizedBox(height: 22),
                  _buildSectionHeader(
                    'GUARDADO PARA DESPUÉS',
                    'Mi biblioteca',
                  ),
                  const SizedBox(height: 11),
                  _buildLibraryRow(compact),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFeatured(double height, bool compact) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFF17131A),
          border: Border.all(color: Colors.white.withOpacity(0.08)),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: compact ? 0.78 : 0.68,
                heightFactor: 1,
                child: Image.network(
                  _series[1].cover,
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                  errorBuilder: (context, error, stackTrace) => const ColoredBox(
                    color: Color(0xFF20232B),
                    child: Center(
                      child: Icon(Icons.movie_outlined, color: _muted, size: 40),
                    ),
                  ),
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Color(0xFF111219),
                    Color(0xF2111219),
                    Color(0xA6111219),
                    Color(0x18111219),
                  ],
                  stops: [0, 0.38, 0.63, 1],
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.center,
                  colors: [Color(0xCC090B10), Colors.transparent],
                ),
              ),
            ),
            Positioned(
              left: compact ? 24 : 38,
              top: 28,
              bottom: 45,
              width: compact ? 480 : 540,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _glassLabel(),
                    const SizedBox(height: 15),
                    Text(
                      'Cyberpunk:\nEdgerunners',
                      style: TextStyle(
                        color: _text,
                        fontSize: compact ? 34 : 43,
                        fontWeight: FontWeight.w700,
                        height: 1.02,
                        letterSpacing: 0,
                      ),
                    ),
                    const SizedBox(height: 13),
                    const Wrap(
                      spacing: 13,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '98% para ti',
                          style: TextStyle(
                            color: _accentSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        _MetaText('2022'),
                        _MetaText('10 episodios'),
                        _MetaText('+18'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'En Night City, David Martínez intenta sobrevivir en un mundo que convierte el cuerpo y los sueños en mercancía.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _text.withOpacity(0.82),
                        fontSize: 12,
                        height: 1.55,
                      ),
                    ),
                    const SizedBox(height: 17),
                    Wrap(
                      spacing: 9,
                      runSpacing: 8,
                      children: [
                        _featuredButton(
                          label: 'Ver',
                          icon: Icons.play_arrow_rounded,
                          primary: true,
                          onPressed: () {},
                        ),
                        _featuredButton(
                          label: '+ Mi lista',
                          icon: Icons.bookmark_add_outlined,
                          primary: false,
                          onPressed: () {},
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 22,
              right: 18,
              bottom: 13,
              child: Row(
                children: [
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 250),
                    opacity: _previewStarted ? 1 : 0.8,
                    child: Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: _previewStarted ? _accent : _muted,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: _accent.withOpacity(0.55),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _previewStarted ? 'VISTA PREVIA' : 'AVANCE',
                          style: const TextStyle(
                            color: _text,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text('·', style: TextStyle(color: _muted)),
                        const SizedBox(width: 8),
                        Text(
                          _isMuted ? 'SILENCIO' : 'SONIDO',
                          style: const TextStyle(
                            color: _text,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  _playerControl(
                    icon: _isPlaying ? Icons.pause_rounded : Icons.play_arrow,
                    tooltip: _isPlaying ? 'Pausar avance' : 'Reproducir avance',
                    onPressed: () => setState(() => _isPlaying = !_isPlaying),
                  ),
                  const SizedBox(width: 8),
                  _playerControl(
                    icon: _isMuted ? Icons.volume_off_rounded : Icons.volume_up,
                    tooltip: _isMuted ? 'Activar sonido' : 'Silenciar',
                    onPressed: () => setState(() => _isMuted = !_isMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glassLabel() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0x551C2028),
            border: Border.all(color: Colors.white.withOpacity(0.12)),
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_awesome, size: 13, color: _accent),
              SizedBox(width: 7),
              Text(
                'Porque te gusta la ciencia ficción',
                style: TextStyle(
                  color: Color(0xFFF0D5D5),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _featuredButton({
    required String label,
    required IconData icon,
    required bool primary,
    required VoidCallback onPressed,
  }) {
    final foreground = primary ? const Color(0xFF201319) : _text;
    return Material(
      color: primary ? _accent : const Color(0x66171B21),
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onPressed,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 15),
          decoration: BoxDecoration(
            border: Border.all(
              color: primary ? _accent : Colors.white.withOpacity(0.24),
            ),
            borderRadius: BorderRadius.circular(6),
            boxShadow: primary
                ? [
                    BoxShadow(
                      color: _accent.withOpacity(0.2),
                      blurRadius: 16,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: foreground),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: foreground,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _playerControl({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0x77101318),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withOpacity(0.25)),
            ),
            child: Icon(icon, size: 17, color: _text),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String kicker, String title) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              kicker,
              style: const TextStyle(
                color: Color(0xFF858B93),
                fontSize: 9,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              title,
              style: const TextStyle(
                color: _text,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const Spacer(),
        TextButton.icon(
          onPressed: () {},
          iconAlignment: IconAlignment.end,
          icon: const Icon(Icons.chevron_right, size: 16, color: _accent),
          label: const Text(
            'Ver todo',
            style: TextStyle(color: _muted, fontSize: 11),
          ),
        ),
      ],
    );
  }

  Widget _buildContinueRow(bool compact) {
    return Row(
      children: [
        for (var index = 0; index < _series.length; index++) ...[
          if (index > 0) const SizedBox(width: 12),
          Expanded(child: _continueCard(_series[index], compact)),
        ],
      ],
    );
  }

  Widget _continueCard(_Series item, bool compact) {
    return Container(
      height: compact ? 105 : 112,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _panel,
        border: Border.all(color: Colors.white.withOpacity(0.08)),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        children: [
          SizedBox(
            width: compact ? 94 : 132,
            height: double.infinity,
            child: Image.network(
              item.cover,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => const ColoredBox(
                color: Color(0xFF22262C),
                child: Icon(Icons.movie_outlined, color: _muted),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 10, 11, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _text,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Text(
                        item.episode,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _muted, fontSize: 9),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          item.remaining,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _muted, fontSize: 8),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${(item.progress * 100).round()}%',
                        style: const TextStyle(color: _muted, fontSize: 8),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: item.progress,
                      minHeight: 3,
                      backgroundColor: Colors.white.withOpacity(0.14),
                      valueColor: const AlwaysStoppedAnimation<Color>(_accent),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLibraryRow(bool compact) {
    final coverWidth = compact ? 94.0 : 116.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < _series.length; index++) ...[
          if (index > 0) SizedBox(width: compact ? 14 : 22),
          SizedBox(
            width: coverWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: AspectRatio(
                    aspectRatio: 0.72,
                    child: Image.network(
                      _series[index].cover,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => const ColoredBox(
                        color: Color(0xFF22262C),
                        child: Icon(Icons.broken_image_outlined, color: _muted),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  _series[index].title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _text,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _series[index].genre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 9),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Series {
  const _Series({
    required this.title,
    required this.cover,
    required this.episode,
    required this.remaining,
    required this.progress,
    required this.genre,
  });

  final String title;
  final String cover;
  final String episode;
  final String remaining;
  final double progress;
  final String genre;
}

class _MetaText extends StatelessWidget {
  const _MetaText(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: const TextStyle(color: _muted, fontSize: 11),
    );
  }
}