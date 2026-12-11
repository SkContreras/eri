| Condición | IDs por pasada (de 600) | Mediana de IDs | Repeticiones en el tramo | Inválidas en toda la captura | Mediana de p95 (ms) |
| --- | --- | ---: | --- | --- | ---: |
| ERI release original, XWayland | 263, 270, 259 | 263 | 107, 66, 47 | 0, 0, 0 | 69.0 |
| mpv equivalente, XWayland y VA-API copy | 263, 278, 259 | 263 | 0, 0, 0 | 0, 0, 0 | 59.0 |
| ERI release original, ventana pequeña | 357, 328, 349 | 349 | 12, 21, 0 | 0, 0, 0 | 49.0 |
| ERI release original, Wayland | 121, 116, 125 | 121 | 4, 2, 2 | 0, 0, 0 | 146.3 |
| ERI con sonda, referencia XWayland | 239, 232, 218 | 232 | 3, 4, 5 | 0, 0, 0 | 79.5 |
| Sonda con CPU y textura EGL | 226, 214, 203 | 214 | 1, 0, 2 | 0, 0, 0 | 78.6 |
| Sonda con deslizador estático | 151, 167, 134 | 151 | 0, 0, 0 | 0, 0, 0 | 108.6 |
| Sonda con video-timing-offset=0 | 186, 184, 194 | 186 | 6, 1, 0 | 0, 0, 0 | 94.4 |
| Prototipo de ventana X11 directa | 153, 139, 141 | 141 | 0, 0, 1 | 0, 0, 0 | 107.2 |
| Sonda nativa, espera de mpv predeterminada | 138, 137, 137 | 137 | 2, 3, 3 | 0, 0, 0 | 109.4 |
| Sonda nativa, BLOCK_FOR_TARGET_TIME=0 | 129, 136, 127 | 129 | 5, 5, 2 | 0, 0, 0 | 125.8 |
