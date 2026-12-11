# Identificar anime desde una captura

Disponible en la rama feat/episode-downloads. La barra lateral de escritorio
tiene una entrada Identificar anime; Android incorpora la página en su navegación.

## Alcance

- Seleccionar JPG, PNG, WEBP, GIF (primer fotograma) o BMP local; reescalar y
  codificar PNG en memoria. Límite de 24 MiB, 32 megapíxeles y 960 px de lado.
- Pegar imagen del portapapeles nativo en Linux y Windows, incluido Ctrl+V.
- Importar un clip MP4, MOV, M4V, WebM o MKV local (hasta 250 MiB, tres minutos).
  En escritorio requiere ffmpeg y ffprobe en PATH; no se descargan ni instalan
  ejecutables automáticamente. Extrae como máximo tres fotogramas localmente.
- Buscar secuencialmente por trace.moe con anilistInfo y cutBorders=1.
  La coincidencia muestra título, episodio, tiempo, similitud, fotogramas
  coincidentes y vista previa temporal; utiliza AniList ID para abrir su
  ficha exacta. Busca el título en el catálogo unificado de anime; la
  equivalencia con la fuente no se presume.
- Las imágenes no se persisten ni se transmiten hasta que el usuario pulsa
  Identificar. El cliente no usa cookies ni tokens de reproducción. El vídeo
  completo no se envía. Resultados en caché RAM durante dos minutos, máximo
  12 huellas; las vistas previas pueden caducar. El servicio externo recibe
  las capturas y puede aplicar sus propias condiciones de tratamiento.
- Una similitud no es una probabilidad calibrada. No se ocultan coincidencias
  débiles, pero se etiquetan como inciertas. Se descartan resultados adultos
  o de clasificación desconocida antes de mostrar su título o vista previa.
- Si la cuota falla después de uno o más fotogramas, se muestran los resultados
  parciales y se informa del límite. Nunca se usa un proveedor alternativo
  de forma silenciosa.

## Fuera de esta primera integración

No se descargan Reels, TikToks ni otros vídeos a partir de enlaces. Se importa
un clip que el usuario ya tiene o una captura. SauceNAO y modelos visuales
complementarios requieren revisar permisos, claves y tratamiento de datos;
no se configuran todavía. No hay reconocimiento de fan art garantizado,
recorte manual, recepción de archivos arrastrados ni acceso directo a
temporadas, historial o favoritos sin una identidad verificada en ERI.
El portapapeles y la extracción de vídeo en Android no están implementados.

## Verificación

Consultar los workflows de la rama antes de publicar. Los tests unitarios
usan respuestas de ejemplo, no envían capturas del usuario a servicios.
Los tests nativos de clip generan material sintético y comprueban la
extracción local con FFmpeg. Realizar pruebas manuales de portapapeles,
navegación y consulta real con capturas que el usuario elija.

Documentación de la API: https://soruly.github.io/trace.moe-api/
Especificación: https://github.com/soruly/trace.moe-api/blob/master/swagger.yaml
