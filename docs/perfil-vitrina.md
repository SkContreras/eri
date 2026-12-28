# Vitrina del perfil de Eri

En **Mi perfil → Vitrina → Personalizar** se pueden ordenar hasta cinco logros o medallas, elegir el color y equipar un estandarte, un marco, una decoración de portada y un título. La vista previa refleja el borrador. **Cancelar** lo descarta y **Guardar cambios** conserva la selección. Quien visita otro perfil solo puede inspeccionar las piezas que el servidor haga visibles.

## Probar el diseño y los iconos

Desde la raíz del repositorio, con el SDK de Flutter del proyecto, ejecuta la demo local.

```sh
flutter pub get
flutter run -d linux -t tools/community/preview_profile.dart
```

La [demo](../tools/community/preview_profile.dart) usa el mismo panel que Eri, sin iniciar sesión. Incluye datos ficticios y guarda los cambios en memoria hasta que cierres la demo. Pulsa **Luna** para ver otro perfil.

1. Coloca tu arte en [`assets/community/showcase/`](../assets/community/showcase/). La carpeta ya está declarada en `pubspec.yaml`.
2. Para probar una pieza en la demo, nombra el archivo con su ID y la extensión `.webp` o `.png`. Si están los dos, la demo usa WebP. Detén y vuelve a ejecutar la demo al añadir archivos.
3. En la aplicación, envía el nombre de archivo en `icon`. El nombre puede diferir del ID. Usa el nombre exacto, sin carpetas ni URL. Si falta el archivo o no se puede leer, el perfil dibuja un símbolo de respaldo.

| Pieza y valor de `kind` | Archivo de ejemplo para la demo | Tamaño sugerido | Cómo se coloca |
| --- | --- | --- | --- |
| Medalla `medal` | `marathon.png` | 256 × 256 | Cabe en una casilla, incluidas las cintas |
| Logro `achievement` | `night.png` | 256 × 256 | Comparte los cinco espacios con las medallas |
| Estandarte `banner` | `aurora.webp` | 256 × 416 | Cuelga del borde superior de la portada |
| Marco `frame` | `solar.webp` | 512 × 512 | Se superpone al avatar. Deja transparente el círculo central de unos 410 px |
| Decoración `decoration` | `sky.webp` | 1600 × 400 | Se superpone a la portada y se desvanece hacia abajo |
| Título `title` | `otaku.png` | 128 × 128 | El icono acompaña a `name` junto al nombre del usuario |

Usa fondos transparentes. El perfil conserva la proporción y los colores originales. Los nombres de archivo admiten de 1 a 80 letras ASCII, números, guiones o guiones bajos antes de la extensión. La foto de perfil y la portada siguen usando **Editar perfil**.

## Entregar datos al perfil

Añade el objeto opcional `showcase` a la ficha propia que recibe [`Community.card`](../lib/services/profiles/community.dart) y a la ficha pública que devuelve `Community.profile(target)` dentro de `profile`. En las respuestas que actualicen la ficha completa, incluye también `showcase`. El [modelo de presentación](../lib/services/profiles/profile_showcase.dart) acepta este ejemplo.

```json
{
  "showcase": {
    "level": { "number": 42, "xp": 7350, "nextXp": 10000 },
    "stats": { "anime": 142, "hours": 520, "rooms": 28, "streak": 7 },
    "items": [
      {
        "id": "marathon", "kind": "medal", "name": "Maratonista",
        "description": "Terminaste una temporada en un fin de semana.",
        "rarity": "legendary", "icon": "marathon.png", "glyph": "fire"
      },
      {
        "id": "night", "kind": "achievement", "name": "Noctámbulo",
        "rarity": "epic", "icon": "night.png", "glyph": "moon"
      },
      { "id": "aurora", "kind": "banner", "name": "Aurora", "icon": "aurora.webp" },
      { "id": "solar", "kind": "frame", "name": "Órbita solar", "icon": "solar.webp" },
      { "id": "sky", "kind": "decoration", "name": "Estrellas", "icon": "sky.webp" },
      { "id": "otaku", "kind": "title", "name": "Otaku", "icon": "otaku.png" }
    ],
    "look": {
      "accent": "peach",
      "pins": ["marathon", "night"],
      "banner": "aurora",
      "frame": "solar",
      "decoration": "sky",
      "title": "otaku"
    }
  }
}
```

- **Nivel y estadísticas** son opcionales. Envía enteros entre 0 y 2 147 483 647. La barra usa `xp / nextXp` si se conocen ambos valores y el objetivo es positivo. Se omiten las métricas ausentes.
- **Colección** usa `items`. Requiere `id` estable y único de 1 a 80 caracteres (`A-Z`, `a-z`, `0-9`, `_`, `-`), `kind` y `name` de hasta 100 caracteres. La descripción opcional admite hasta 500. Si un ID se repite se conserva la primera pieza válida.
- **Rareza** admite `common` (predeterminada), `rare`, `epic`, `legendary` y `special`. El campo opcional `glyph` elige un símbolo de respaldo entre `moon`, `fire`, `music`, `star`, `spark`, `bolt`, `flower`, `heart` y `rocket`.
- **Apariencia** usa `look`. Se conserva el orden de los primeros cinco IDs válidos y distintos de `pins`. Para quitar una pieza equipada, omite su clave. `accent` admite `automatic`, `peach`, `rose`, `violet`, `ocean` y `mint`. Los IDs ausentes de la colección o de otra categoría se descartan.

## Conectar el guardado público

La implementación actual de [`ShowcaseStore.onDevice` en la barra social](../lib/views/community/social_bar.dart) guarda la apariencia por cuenta en Hive, bajo `eri-showcase-v1-<código>`. Solo el propietario lee esas preferencias en ese dispositivo. Las visitas ven exclusivamente lo que su respuesta pública incluya en `showcase`. Una ficha antigua sigue funcionando sin inventar niveles ni premios.

Cuando tu servicio esté listo, sustituye el almacén local por `ShowcaseStore(save: guardarApariencia)`, sin `readLocal`. El callback tiene la firma `Future<void> guardarApariencia(String owner, Map<String, Object> look)`. Recibe únicamente el objeto `look` del ejemplo.

1. Identifica al usuario mediante la sesión, comprueba que coincide con `owner` y valida en el servidor la propiedad, el tipo de cada pieza, el límite de cinco y el color. El sistema de logros es el que concede los objetos y calcula el nivel.
2. Guarda la selección completa. Devuelve la ficha actualizada y reemplaza el mapa de `showcase` en `Community.card` antes de notificar a la interfaz. Si falla el guardado, lanza una excepción. El editor conservará el borrador para reintentar.
3. Entrega en cada consulta pública únicamente las piezas y métricas que esa visita pueda ver. Todo lo incluido en `items` se puede consultar con **Ver colección**, aunque no aparezca entre los cinco destacados.

## Verificación

```sh
flutter test test/profile_showcase_test.dart test/community_ui_test.dart
ERI_PROFILE_SCREENSHOTS=build/perfil flutter test test/profile_preview_test.dart
```

La segunda orden genera capturas de escritorio y móvil con los datos de la demo. En Linux utiliza Noto Sans si está instalada.
