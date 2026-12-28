# Remasterización de episodios en Sameeri

Para ver un episodio de 320p a pantalla completa, empieza por [**Anime4K → Ultra SD**](anime4k.md). Los shaders vienen con la aplicación. No hace falta instalar FFmpeg, Python ni modelos para esa opción de reproducción.

La edición de escritorio de GitHub incluye dos funciones adicionales. **Remaster IA** prueba un modelo local durante la reproducción. **Remasterizar episodio** crea una copia permanente de una descarga terminada. Son opciones independientes. Puedes exportar aunque el reproductor de tu equipo carezca del filtro VapourSynth.

### Compatibilidad comprobada

| Entorno | Durante la reproducción | Al exportar |
| --- | --- | --- |
| Arch Linux con mpv, VapourSynth y NCNN compatibles | Shaders, filtro temporal y modelos si el dispositivo permite el procesamiento | FFmpeg y las herramientas externas elegidas |
| Ubuntu 24.04 con libmpv 0.37 de la distribución | Shaders y filtro temporal. Esta compilación carece de VapourSynth. | VSPipe funciona independientemente de libmpv. |
| Windows con la DLL de media_kit incluida | Shaders y limpieza espacial. Esta DLL carece de VapourSynth y rechazó `atadenoise`. | Se comprobó la ruta de CPU con FFmpeg externo. Los modelos requieren un entorno Vulkan compatible. |
| Windows x64 con el instalador o ZIP de GitHub Releases 0.1.28 | Limpieza temporal y VapourSynth con Real-CUGAN o Real-ESRGAN XS y V3. La fluidez depende de la GPU y del vídeo. | Las herramientas de exportación siguen siendo independientes. |

Otra compilación del mismo sistema puede tener capacidades distintas. Sameeri comprueba el motor durante la sesión. La [configuración del proveedor de la DLL](https://github.com/media-kit/libmpv-win32-video-build/blob/master/packages/ffmpeg.cmake) limita los filtros de FFmpeg incluidos en el reproductor.

### Reproducción en Windows x64

La versión 0.1.28 de GitHub Releases para Windows incluye el motor. Para la reproducción, el instalador y el ZIP ya contienen los archivos necesarios. Las instrucciones de preparación manual se destinan a quien compila su propia versión.

En **Ajustes → Restauración de vídeo** activa **Renderizar hasta 4K** y abre de nuevo el episodio. El modo amplía la textura hasta 3840 × 2160 respetando la proporción del vídeo. La red mantiene su límite de 2× o 4× y mpv completa la ampliación. La pantalla puede ser de 1080p. El botón de Anime4K muestra el tamaño confirmado al pasar el puntero. El indicador de resolución del archivo conserva el tamaño original.

En **Anime4K** usa **Personalizado** con **Limpieza temporal** para probar `atadenoise`, o **Remaster IA** para activar VapourSynth en SDR hasta 720p. Son perfiles distintos. Ante una pérdida sostenida de velocidad, Eri sustituye la inferencia por shaders durante la sesión. Si persiste la sobrecarga gráfica, puede reducir la resolución. El modo de compatibilidad con Vanguard se mantiene.

Para reproducir el entorno de prueba, guarda en una misma carpeta [7zr.exe de 7-Zip 26.06](https://github.com/ip7z/7zip/releases/tag/26.06), [mpv-dev x86_64 estándar de shinchiro](https://github.com/shinchiro/mpv-winbuild-cmake/releases/tag/20261210), [Python 3.13.13 embebido x64](https://www.python.org/ftp/python/3.13.13/python-3.13.13-embed-amd64.zip), [VapourSynth64 Portable R83](https://github.com/vapoursynth/vapoursynth/releases/tag/R83), [la rueda win_amd64 de NCNN 17.1.2](https://pypi.org/project/vapoursynth-mlrt-ncnn/17.1.2/#files) y [models.v15.16.7z](https://github.com/AmusementClub/vs-mlrt/releases/tag/v15.16). Desde la raíz del proyecto ejecuta con Python 3.11 o posterior

```powershell
python scripts/prepare_windows_restoration.py .\paquetes .\motor-eri
```

El script verifica los seis SHA-256 antes de extraer archivos a una carpeta nueva. En una copia de prueba de Eri para Windows, coloca `libmpv-2.dll` y la carpeta `restoration` de ese resultado junto al ejecutable. El entorno es privado de esa instalación. No se descargan modelos al abrir el reproductor.

Para repetir la prueba nativa de reproducción configura `ERI_NATIVE_RESTORATION_TEST=1`, `ERI_TEST_LIBMPV` con la ruta de la DLL y `ERI_VS_TEST_ROOT` con la ruta de la carpeta `restoration`. Con FFmpeg en PATH ejecuta `flutter test test/episode_restoration_native_test.dart`. Para comprobar también la textura, compila el punto de entrada separado `scripts/windows_restoration_probe.dart` en una copia de prueba, coloca un clip local sintético 16:9 de 15 segundos llamado `test.mp4` junto al ejecutable y ejecútalo con el argumento `custom`, `ultraSd` o `remaster`. El resultado se escribe en `probe.log`.

## Guardar una copia

1. Instala [FFmpeg y FFprobe](https://ffmpeg.org/download.html) y añade la carpeta de ambos ejecutables al `PATH` antes de iniciar Sameeri. Deben estar disponibles el codificador `libx264` y los [filtros](https://ffmpeg.org/ffmpeg-filters.html) del método elegido.
2. Abre **Descargas** y selecciona la varita **Remasterizar episodio** junto al botón de reproducción. Si el episodio ya está en uso, ciérralo antes de exportar.
3. Elige el método y activa o desactiva **Limpieza temporal**. Para un primer ensayo, usa **CPU · Limpieza y Lanczos**. Si la imagen ya es limpia, compara con la limpieza temporal desactivada.
4. Pulsa **Guardar copia…** y elige un nombre `.mkv` nuevo fuera de la biblioteca de descargas. Reserva espacio para la salida completa. El procesamiento puede tardar más que la duración del episodio.
5. Espera a **Copia verificada y guardada**. Se muestra la ruta del archivo nuevo. Puedes cancelar desde el diálogo. La descarga original se conserva y la copia se administra por separado.

| Método | Entrada máxima | Requisitos y procesamiento |
| --- | --- | --- |
| CPU | 1920 × 1080 | FFmpeg con `deblock`, `chromanr`, `scale` y `cas`. Limpieza espacial, Lanczos y nitidez moderada. |
| Ultra SD | 960 × 480 | FFmpeg con Vulkan y `libplacebo`. Usa los shaders incluidos con Sameeri y elige una o dos ampliaciones según la salida. |
| Real-CUGAN | 1280 × 720, dimensiones pares | VSPipe, BestSource, NCNN con Vulkan y el modelo conservador de 2× o 4×. |
| Real-ESRGAN AnimeVideoV3 | 1280 × 720, dimensiones pares | El mismo entorno de inferencia y la red AnimeVideoV3 de 4×. Para producir 2× se reduce la salida de la red. |

Todos los métodos permiten añadir `atadenoise` con una ventana de cinco fotogramas. En los métodos neuronales externos se aplica tras la inferencia. La opción de CPU sigue disponible durante la protección de Vanguard. Si se activa la protección durante una exportación por GPU, se interrumpe el trabajo.

Se aceptan MP4 y listas HLS locales verificadas por el gestor, en SDR, con píxeles cuadrados y sin rotación. La salida es H.264 4:2:0 en MKV, CRF 17, ajustada al rectángulo de 1920 × 1080 con dimensiones pares. Un vídeo 4:3 queda en 1440 × 1080. Se copian las pistas de audio compatibles y los subtítulos de texto se convierten a SubRip. Esta conversión puede perder estilos. Si una pista no se puede convertir o falta un motor, la exportación falla y conserva el original.

El gestor valida las rutas antes de abrirlas, limita FFmpeg a archivos locales y mantiene la descarga en uso durante la operación. Codifica en una carpeta temporal junto al destino. Comprueba las dimensiones, el número de pistas y la duración del archivo. Cuando el contenedor la ofrece, comprueba también la duración de la pista de vídeo antes de publicar la copia. Rechaza nombres existentes. El tiempo y espacio necesarios dependen del material y del equipo.

## Preparar los modelos opcionales

Sameeri no descarga pesos ni ejecuta instaladores. Un vídeo de streaming llega al motor como fotogramas decodificados. La exportación abre la ruta de una descarga local validada. Los pesos y las muestras de imagen permanecen en el equipo.

### 1. Entorno de inferencia

La prueba de integración usa Python 3.13, [VapourSynth R81](https://pypi.org/project/VapourSynth/81/), [BestSource 23](https://pypi.org/project/vapoursynth-bestsource/23/) y [vs-mlrt NCNN 17.1.1](https://pypi.org/project/vapoursynth-mlrt-ncnn/17.1.1/). Se requiere un controlador Vulkan compatible. BestSource y VSPipe se usan en la exportación. Para la reproducción en vivo se necesita que la biblioteca libmpv de la aplicación tenga el filtro [VapourSynth](https://mpv.io/manual/stable/#video-filters-vapoursynth) y cargue el complemento NCNN en **su propio entorno**.

Para probar la exportación en un entorno virtual de Linux, ejecuta desde la raíz de la rama

```sh
python3.13 -m venv "$HOME/.sameeri/venv"
. "$HOME/.sameeri/venv/bin/activate"
python -m pip install --only-binary=:all: VapourSynth==81 vapoursynth-bestsource==23 vapoursynth-mlrt-ncnn==17.1.1
python -c "import vapoursynth as vs; print(vs.__version__, vs.core.ncnn.Version(), vs.core.bs.VideoSource)"
vspipe --version
```

En Windows, con Python 3.13 x64 y PowerShell, puedes usar

```powershell
py -3.13 -m venv "$HOME/.sameeri/venv"
$env:Path = "$HOME/.sameeri/venv/Scripts;$env:Path"
python -m pip install --only-binary=:all: VapourSynth==81 vapoursynth-bestsource==23 vapoursynth-mlrt-ncnn==17.1.1
python -c "import vapoursynth as vs; print(vs.__version__, vs.core.ncnn.Version(), vs.core.bs.VideoSource)"
vspipe --version
```

Si el gestor de paquetes no encuentra una distribución compatible, consulta las instrucciones de [VapourSynth](https://www.vapoursynth.com/doc/installation.html) y [vs-mlrt](https://github.com/AmusementClub/vs-mlrt). Conserva las bibliotecas compartidas que acompañan a cada complemento. Copiar solo un archivo `.so` o `.dll` puede impedir que se cargue.

En una instalación de VapourSynth R81 para reproducción en vivo, comprueba el entorno con `python -m vapoursynth check-env`. Si VSScript indica que desconoce la ruta de Python, ejecuta `python -m vapoursynth config` con el Python que deba usar mpv. Este comando actualiza la configuración de VapourSynth del usuario. Para comprobar qué instalación carga el complemento, consulta `python -m vapoursynth get-plugin-dir`.

En Arch, si inicias mpv sin cargar el perfil de la sesión, puede faltar la ruta de VSScript aunque la configuración sea válida. Usa el Python que tiene NCNN para comprobar la ruta antes de abrir el reproductor.

```sh
export VSSCRIPT_PATH="$(python -m vapoursynth get-vsscript)"
python -m vapoursynth check-env
```

Inicia Sameeri desde la misma terminal para que encuentre `vspipe`, `ffmpeg` y `ffprobe`. Si prefieres el lanzador del escritorio, configura su entorno para incluir las carpetas de los ejecutables en el `PATH`. Instalar VSPipe por separado no añade el filtro VapourSynth a una compilación de libmpv que carezca de él.

### 2. Pesos de las redes

Descarga [models.v15.16.7z de vs-mlrt](https://github.com/AmusementClub/vs-mlrt/releases/download/v15.16/models.v15.16.7z) desde la [publicación v15.16](https://github.com/AmusementClub/vs-mlrt/releases/tag/v15.16). Son unos 852 MB. Instala [7-Zip](https://www.7-zip.org/) con `7z` o `7zz` en el `PATH`. Con Python 3.11 o posterior, pasa al programa la ruta del paquete descargado.

```sh
python scripts/prepare_remaster_models.py models.v15.16.7z
```

La herramienta verifica el SHA-256 `d4eaa8c1c4459082185a9e1a2c54d7e2c776abeea6aef6aee0cb8f6c151dfb02` antes de extraer los cuatro archivos. Crea la siguiente estructura en tu carpeta de usuario y rechaza una carpeta de destino ya existente.

```text
.sameeri/models/
├── cugan/
│   ├── up2x-latest-conservative.onnx
│   └── up4x-latest-conservative.onnx
└── RealESRGANv2/
    ├── RealESRGANv2-animevideo-xsx2.onnx
    └── realesr-animevideov3.onnx
```

Si ya tienes los pesos en otro lugar, asigna a `SAMEERI_REMASTER_MODELS` la ruta absoluta de la carpeta que contiene `cugan` y `RealESRGANv2`. La variable tiene prioridad. Sin ella se busca primero `.sameeri/models` y luego `models` junto al complemento NCNN. La opción `--directory` del programa permite extraer en otra carpeta nueva.

### 3. Comprobar la instalación y elegir el motor

```sh
python scripts/test_remaster_models.py
python scripts/test_remaster_mpv.py
```

La primera prueba genera un vídeo sintético y verifica los dos modelos, el procesamiento por bloques de una imagen de 568 × 320 y las marcas de tiempo de la salida de VSPipe. La segunda requiere un ejecutable `mpv` con Lua y VapourSynth. Comprueba si puede aplicar los filtros a una reproducción en curso, mostrar fotogramas y volver al tamaño original. El ejecutable del sistema puede diferir de la biblioteca que carga Sameeri. Con `--temporal-only` la segunda prueba funciona sin los modelos.

## Modalidades de Remaster IA

En **Ajustes → Avanzado → Vídeo y fuentes → Motor de vídeo** selecciona **Anime4K → Remaster IA**. Abre **Restauración de vídeo** y elige la modalidad y el modelo. Guarda los cambios y abre el episodio. El botón de comparación indica qué modelo está activo.

| Modalidad | Entrada de la red | Ampliación neuronal |
| --- | --- | --- |
| Rendimiento | Hasta el área de 480 × 270 con Real-ESRGAN o 384 × 216 con Real-CUGAN | 2× |
| Equilibrado (predeterminado) | Hasta el área de 640 × 360 con Real-ESRGAN o 448 × 252 con Real-CUGAN | 2× |
| Máxima calidad | Fuente completa | Hasta 4× con fuentes de hasta 960 × 480 y una salida superior a 2,4× en ambos ejes. En los demás casos, 2× |

Cuando reduce la entrada de la red, Eri suma parte de la corrección de luminosidad al vídeo original ampliado y conserva su color. **Renderizar hasta 4K** controla la textura final en los perfiles con escalado. mpv completa la ampliación y adapta la imagen a tu pantalla. La etiqueta 720p del reproductor indica la resolución de la fuente. La limpieza temporal y el límite de ampliación de **Personalizado** son independientes.

**Automático** usa Real-ESRGAN XS para 2× y V3 para 4×. En Máxima calidad elige Real-CUGAN si detecta compresión o ruido. Puedes fijar cualquiera de las dos familias. El motor de reproducción usa FP16, dos solicitudes simultáneas y dos flujos NCNN. Procesa las imágenes pequeñas enteras y las grandes por bloques con solapamiento. Puede reutilizar el resultado si todos los planos decodificados coinciden, manteniendo el tiempo de cada cuadro. La exportación independiente conserva el procesamiento a resolución completa.

La reproducción requiere decodificación por hardware con copia, una fuente SDR de matriz y rango conocidos, hasta 720p y una ampliación efectiva. Si el motor falla o no produce las dimensiones esperadas, la sesión vuelve a Anime4K y avisa. Si la reproducción pierde fluidez, se reducen los filtros. La exportación conserva el método que elegiste y comunica el error si no se puede completar. **No se garantiza tiempo real** en una GPU determinada.

## Referencias

Los modelos corresponden a [Real-CUGAN](https://github.com/bilibili/ailab/tree/main/Real-CUGAN) y [Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN). La ejecución usa el complemento NCNN de [vs-mlrt](https://github.com/AmusementClub/vs-mlrt) desde [Remaster.vpy](../assets/anime4k/Remaster.vpy). El repositorio de Sameeri no distribuye los pesos.
