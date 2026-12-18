# Motor de extracción y extensiones de Eri

Para empezar, consulta [cómo añadir, crear y probar una extensión](extensiones.md). El [lector de ejemplo](ejemplos/mi-estudio.js) funciona como archivo independiente. El [prompt para adaptar una web](prompt-extension.txt) incluye el formato de los datos que espera Eri.

## A. Cómo medir el costo local

La referencia es [main en 50475d8](https://github.com/SkContreras/eri/commit/50475d89fd611384e7856a6385f5904f93fccc07). Se usaron Linux x64, Flutter 3.50.1 en modo de pruebas, QuickJS nativo y una base temporal Isar. El catálogo contiene 80 tarjetas en 135 843 unidades UTF-16. La respuesta se entrega desde una función local. El tiempo incluye el puente, la extracción y la construcción de los modelos. La red externa y la reproducción quedan fuera de la prueba.

| Operación | Antes (ms) | Ahora (ms) | CPU anterior por 9 operaciones (ms) | CPU nueva por 9 operaciones (ms) |
| --- | ---: | ---: | ---: | ---: |
| Crear, inicializar y cerrar una extensión mínima | 62,176 | 4,428 | 290 | 50 |
| Solicitar una lista vacía a una instancia activa | 21,366 | 0,508 | 40 | <10 |
| Leer ocho veces el mismo selector | 100,708 | 18,560 | 1 050 | 250 |
| Consultar ocho selectores distintos | 75,900 | 16,627 | 740 | 250 |
| Consultar el catálogo con caché de página vacía | 381,163 | 51,034 | 3 310 | 530 |
| Repetir con la página en caché | 362,930 | 1,078 | 3 170 | 20 |

Se alternaron tres ejecuciones por versión. Para cada operación se hizo un calentamiento y nueve repeticiones. La tabla muestra la mediana de las tres medianas de tiempo y la mediana de los tres totales de CPU. El contador de Linux en `/proc/self/stat` suma los tiempos de usuario y sistema de todo el proceso, incluidos los trabajadores y el recolector. La resolución fue de 10 ms. Una muestra por debajo de esa resolución puede consumir CPU.

Durante la lectura con caché vacía, la mediana del mayor intervalo entre muestras de un temporizador de 1 ms en el isolate principal pasó de 337,820 a 3,691 ms. Es un indicador de cuánto tarda el bucle de eventos en recuperar el control. Los cuadros por segundo requieren medición en la aplicación. El adaptador anterior conservaba 322 nodos del árbol HTML para el catálogo. El nuevo conserva cero nodos y un resumen de datos. Esa cuenta mide objetos concretos del adaptador y no equivale al consumo de RAM del proceso.

Para reproducir, ejecutar estos comandos en la rama y en una copia de la referencia con el mismo archivo de medición en `tools/extensions/`.

```sh
flutter pub get
bash tools/build_quickjs_test_library.sh "$PWD/build/quickjs-native-test"
export LIBQUICKJSC_TEST_PATH="$PWD/build/quickjs-native-test/libquickjs_c_bridge_plugin.so"
flutter test --no-pub --reporter expanded tools/extensions/benchmark_test.dart
```

## B. QuickJS y el puente asíncrono

Cada extensión conserva su propia instancia mientras está activa. Las fuentes de CryptoJS, JSEncrypt y md5 se leen en paralelo del paquete de Flutter. Cada instancia compila una biblioteca cuando el script accede por primera vez a su variable global. Las respuestas asíncronas del puente solicitan una ejecución de los trabajos pendientes después de salir de la llamada nativa. Cada ocho avisos se cede el turno al bucle de eventos. Para temporizadores y otros caminos sin aviso queda una comprobación que pasa de 20 a 160 ms y se cancela al terminar.

Se descartó guardar bytecode. [QuickJS vincula su formato a la versión del motor](https://bellard.org/quickjs/quickjs.html#Executing-the-bytecode) y el puente de `quickjs_engine 0.1.7` carece de una interfaz pública de importación y exportación. Un cambio en la plantilla de importación se aplica automáticamente solo a las versiones conocidas por su huella SHA-256.

## C. Compartir el análisis y acotar lo que se conserva

- El analizador de cada operación conserva hasta tres documentos con un máximo conjunto de 524 288 unidades UTF-16 por contexto de análisis. La eliminación de elementos trabaja en una copia. CSS y XPath comparten el original.
- La [compilación de CSS](https://pub.dev/documentation/csslib/latest/parser/parseSelectorGroup.html) admite hasta 64 selectores en caché. El evaluador interno de `html 0.15.6` permite reutilizarlos. Antes de cambiar la versión fijada hay que comprobar la compatibilidad del evaluador y repetir las pruebas de consultas.
- El puente guarda una referencia al último HTML de entre 8 192 y 524 288 unidades para las consultas de texto, atributos y XPath. Conserva hasta 32 resultados breves para ese documento y los descarta al terminar la llamada. Un cambio de documento invalida la referencia.
- El importador por URL reutiliza hasta 32 expresiones regulares definidas por la aplicación. Unifica lecturas simultáneas y conserva únicamente el resumen de los resultados. El límite por instancia es de diez entradas, dos minutos y 1 048 576 unidades de JSON serializado. Los errores y los resúmenes que exceden el límite quedan fuera de la caché. Las referencias de medios y episodios tienen límites propios.

## D. Trabajo en segundo plano y prioridades

Los [isolates reutilizables de Dart](https://dart.dev/language/isolates#sending-multiple-messages-between-isolates-with-ports) reciben consultas HTML desde 8 192 unidades y resultados JSON desde 65 536. La cola admite 32 solicitudes en espera. Se usa un trabajador si el equipo informa menos de cuatro procesadores lógicos y dos en los demás casos. Las consultas interactivas tienen prioridad sobre las descargas en espera. Cada propietario tiene una sola tarea activa por cola. El plazo de espera y el de ejecución son de ocho segundos cada uno. Los trabajadores inactivos se cierran tras 15 segundos.

En las páginas públicas grandes se ejecutan los auxiliares de la plantilla empaquetada en un contexto de QuickJS separado con un límite de 64 MiB. El cuerpo y las direcciones se entregan como datos. Los scripts incrustados en la página carecen de una ruta de ejecución. La lógica JavaScript propia de una extensión de terceros sigue en su instancia original.

## E. Resolver antes de abrir el navegador

Los enlaces MP4 y HLS directos se devuelven de inmediato. Si una extensión indica que necesita navegador, el resolvedor busca medios anunciados en páginas públicas, con seis segundos de presupuesto, siete páginas y ocho fuentes como máximo. Se evitan marcos repetidos y se comparte la comprobación DNS para las calidades de un mismo servidor dentro de esa búsqueda. Cada conexión sigue validando su destino. El navegador externo permanece disponible para las páginas que lo necesitan. Las descargas conservan la exclusión de esa ruta.

## F. Fallos, cancelación y recuperación

La cancelación se propaga a las peticiones del puente, al cliente HTTP público y al analizador. Las tareas pendientes se retiran. Una tarea en ejecución mantiene su plaza hasta salir o hasta que vence su plazo. Se descartan las respuestas tardías. Si una operación asíncrona queda cancelada o vence, la siguiente petición puede iniciar una instancia limpia desde la copia del script. La operación fallida no se repite automáticamente.

Un bucle síncrono dentro del JavaScript de terceros puede seguir bloqueando la instancia. El [control de interrupciones de QuickJS](https://bellard.org/quickjs/quickjs.html#Execution-timeout-and-interrupts) necesita integración nativa. La versión del puente usada aquí no expone ese control. Un temporizador de Dart solo puede actuar cuando recupera el control. También queda medir el rendimiento en Windows y con sesiones reales de proveedores.

## G. Crear una fuente manual

En **Extensiones → Crear fuente**, escribe la URL del catálogo y el nombre que quieres ver en la lista. El nombre es opcional. La plantilla de JavaScript usa el lector genérico incluso si Eri incluye un adaptador específico para el dominio. **Agregar fuente** conserva la selección automática de adaptadores.

Cada método puede delegar en `this.reader` o devolver tus propios datos. Puedes usar `sourceUrl` para consultar la dirección introducida y `this.name` para obtener el nombre de la fuente. Para ajustar los títulos del catálogo, por ejemplo, sustituye solo el método `latest` por el siguiente.

```js
async latest(page) {
  const items = await this.reader.latest(page);
  return items.map(item => ({
    ...item,
    title: item.title.replace(/^Ver /i, '')
  }));
}
```

Adapta `search` para la búsqueda, `detail` para las fichas y sus episodios y `watch` para la reproducción. Conserva la declaración de la clase y las cuatro funciones.

**Probar fuente** ejecuta el código. Utiliza únicamente código de confianza. Eri comprueba la primera página y busca episodios en hasta tres fichas. La prueba verifica que existan los métodos de búsqueda y reproducción, sin ejecutar una búsqueda ni iniciar un video. Cada cambio requiere otra prueba.

**Guardar fuente** instala y activa la versión comprobada. Si ya hay una fuente manual con el mismo nombre y URL, elige otro nombre para conservar ambas.

### Verificación dirigida

```sh
flutter test --no-pub test/create_source_dialog_test.dart test/url_source_import_test.dart test/extension_parser_test.dart test/extension_javascript_runtime_test.dart test/extension_javascript_runtime_native_test.dart test/url_source_runtime_test.dart test/public_source_page_test.dart test/public_video_resolver_test.dart
node --test test/generic_url_source_adapter.test.cjs test/url_source_adapters.test.cjs test/verify_discover_ext.cjs
```

## Compartir extensiones

En **Extensiones**, abre el menú de una fuente instalada, elige **Compartir con un amigo** y selecciona a tu contacto. El mensaje muestra una tarjeta con el nombre y un icono local. Abrir la conversación no instala la extensión ni contacta con el sitio sugerido.

### Enviar tu propia extensión

Ambos equipos necesitan una versión de Eri compatible con adjuntos. Desde **Crear fuente**, guarda tu lector personalizado o importa un archivo JavaScript propio con un identificador único y un sitio HTTPS público. Puedes distribuirlo entre amigos sin registrarlo en un catálogo.

1. En **Compartir con un amigo**, comprueba que tienes permiso para distribuir el archivo. Con **Ver código** puedes revisar si contiene claves, contraseñas o enlaces privados. Al seleccionar un contacto le envías la copia completa, de hasta 512 KiB.
2. En la tarjeta recibida, comprueba el nombre, la versión y el dominio declarado por el remitente. Si confías en el origen, pulsa **Instalar**. Si prefieres ver primero la huella y el archivo, pulsa **Revisar código**. En ambos casos Eri coteja el tamaño, los metadatos y la huella SHA-256 antes de guardar la copia. La huella detecta cambios, pero no acredita la autoría.
3. Abre la fuente instalada, elige la serie y selecciona un episodio. El motor carga el código cuando se utiliza la fuente.

Eri conserva las instalaciones existentes, incluso las desactivadas. Si recibiste una tarjeta antigua sin archivo que tu edición no reconoce, pide que te reenvíen la extensión desde una versión actualizada. Las fuentes HTTPS que usan la plantilla genérica sin modificar siguen compartiendo solo los datos necesarios para reconstruirla y comprobar el catálogo en el equipo receptor.

### Archivos externos

El código externo puede hacer peticiones de red o bloquear la aplicación. Importa solo archivos cuya procedencia y contenido puedas comprobar. Una coincidencia de la huella que publique su autor sirve para detectar cambios en el archivo, pero por sí sola no demuestra que el código sea seguro.

Los nuevos archivos importados y los lectores personalizados tienen un límite de memoria de 64 MiB por instancia de QuickJS. Las peticiones `request`, `fetch` y XHR utilizan conexiones públicas sin el almacén de cookies del perfil. El transporte admite GET, POST y HEAD y limita cada respuesta a 2 MiB. Un servicio que dependa de una sesión del navegador puede requerir otra integración. Las comprobaciones de enlaces de reproducción no aíslan el proceso del reproductor ni controlan todos los destinos de una lista HLS. Sigue vigente el límite de los bucles síncronos descrito arriba.

Un script desconocido que se copie a la carpeta de extensiones queda inactivo hasta que alguien lo revise y apruebe en el dispositivo. Eri conserva la huella del contenido aprobado. Si cambian los bytes, se exige una revisión nueva. Los identificadores del catálogo y de los lectores generados se reservan para sus respectivos mecanismos de instalación.

Puedes comprobar este comportamiento sin enviar mensajes reales.

```sh
flutter test --no-pub test/extension_share_test.dart test/extension_repository_test.dart test/extension_lifecycle_test.dart test/public_source_page_test.dart
```

### Verificar el envío y la reproducción en línea

Con Linux x64, libmpv, Isar y `LIBQUICKJSC_TEST_PATH` configurado según la sección A, la siguiente prueba crea dos bibliotecas temporales, establece la amistad y transfiere un lector de prueba mediante el servicio de Comunidad. Comprueba la eliminación de ambas bibliotecas y utiliza QuickJS y el reproductor nativo para reproducir dos vídeos públicos de prueba. Repite la orden con `--dart-define=ERI_MICROSOFT_STORE=true` para comprobar esa configuración del motor.

```sh
ERI_LIVE_EXTENSION_TEST=1 flutter test --no-pub -r expanded test/extension_attachment_test.dart
```
