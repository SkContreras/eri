# Cierres de Sameeri en Windows con Vanguard

## Qué se está comprobando

El síntoma investigado es un bloqueo o cierre de Sameeri mientras Windows y el juego siguen funcionando. No se ha establecido que Riot cierre el proceso. Hay dos problemas distintos que se pueden probar por separado.

- Flutter documentó [una carrera al decodificar imágenes mientras se presenta la ventana](https://github.com/flutter/flutter/issues/196618). El motor de la interfaz y la decodificación de un episodio son independientes. Usar la CPU para el video no elimina por sí solo el trabajo de la ventana en Direct3D.
- En equipos de prueba sin `vgc` ni `vgk`, Sameeri mostró el estado desconocido. La primera resolución de `GetLastError` podía alterar el error de `OpenServiceW`. Se prepara la llamada antes de abrir el servicio y se comprueba el resultado contra `sc.exe query`. Un servicio ausente se distingue de un error de permisos. [Microsoft explica cuándo capturar el error](https://learn.microsoft.com/en-us/windows/win32/api/errhandlingapi/nf-errhandlingapi-getlasterror) y [win32 documenta el caso de Dart FFI](https://win32.pub/docs/core/functions).

## Variantes del ensayo

| Variante | Flutter | Qué cambia en el motor |
| --- | --- | --- |
| Control | 3.50.1 | Motor utilizado por Sameeri 0.1.27. El código de la aplicación en la comparación es el de la rama de prueba. |
| Estable | 3.50.4 | [Protección multihilo de D3D11](https://github.com/flutter/flutter/pull/196991). Es la versión fijada en `.fvmrc`. |
| Experimental | 3.52.0-0.2.pre | [Cambio de ANGLE que corrige la carrera EGL/GL](https://github.com/flutter/flutter/pull/198072). Solo se usa en el ensayo. |

La matriz de [Windows](../.github/workflows/windows-graphics.yml) comprueba las revisiones completas del SDK y de ANGLE. La beta cambia también otros componentes de Flutter. Requiere adaptar el nuevo valor `ResizeImagePolicy.cover` en una copia temporal de `extended_image_library` y resolver su versión de `test_api`. El script no edita la caché global ni el archivo de dependencias bloqueadas de la versión estable. Un resultado diferente en la beta no aísla por sí solo el efecto de ANGLE.

## Comportamiento de Sameeri

### Reproducción normal

En Windows, Sameeri respeta el modo de vídeo, Anime4K y Remaster IA elegidos en el perfil. La aplicación no consulta los servicios de Riot durante el uso normal. La recuperación del reproductor web, la reducción de calidad por rendimiento y el marcador de salida inesperada siguen funcionando por separado.

Al cerrar la ventana, Sameeri permite primero que los reproductores y las descargas terminen sus tareas. Si algún observador cancela la salida, se sigue dibujando. Cuando se aprueba, la ventana principal deja de enviar fotogramas nuevos y espera el informe de rasterización del último enviado. La espera adicional tiene un límite de 1250 ms por si Flutter no entrega ese informe. Esto reduce el solapamiento entre la presentación y la destrucción de la vista. No garantiza que un controlador gráfico bloqueado responda.

### Compatibilidad opcional

**Ajustes → Avanzado → Vídeo y fuentes → Compatibilidad con Vanguard** recupera el comportamiento anterior. Viene desactivado. Solo cambia la aplicación. Al desactivarlo, vuelve a abrir el episodio para que se cree con el decodificador elegido. El comparador de motores de esta guía sigue usando deliberadamente el modo de compatibilidad.

Con esa opción habilitada se aplica lo siguiente.

- Solo se consultan los estados de los servicios `vgc` y `vgk`. Si uno está activo, en transición o su estado es desconocido, se mantienen las restricciones de compatibilidad. No se modifica la configuración ni el arranque de los servicios.
- Cada dos segundos se intenta una consulta en un trabajador separado. Se permite una sola en curso. Transcurrido un segundo sin una lectura válida se aplica la protección. Las comprobaciones de inicio, reanudación y admisión siguen siendo inmediatas. Una respuesta tardía no revierte una decisión más reciente.
- El carrusel espera 650 ms en Windows antes de precargar la portada siguiente. Agrupa cambios rápidos de selección y evita dos precargas simultáneas. Con la protección activa omite esa precarga y la extracción de nuevos colores de las portadas. Conserva los colores ya calculados o usa la paleta basada en el título. Los resultados obsoletos se descartan.
- Si el registro local ya está habilitado, las entradas `[WindowsTiming]` en `jiruhub.log` permiten separar la duración de la consulta (`servicePoll`), la ida y vuelta al trabajador (`pollRoundTrip`), el cierre de cada propietario y la espera de destrucciones nativas (`nativeDisposals`). Las cifras están en microsegundos. Una marca `pendingUs` indica que el cierre seguía pendiente a los dos segundos. No se liberan recursos antes de recibir la confirmación. Las entradas nuevas no contienen títulos de medios ni direcciones.

La [copia de media_kit](../third_party/media_kit/ERI_PATCH.md) programa la destrucción de mpv cinco segundos después de liberar el reproductor. Si se sale de inmediato, la métrica `nativeDisposals` puede incluir prácticamente esos cinco segundos. Una espera de esa duración durante la salida es compatible con el diseño actual. No explica por sí sola un bloqueo en plena navegación.

## Prueba de reproducción acelerada con ambos servicios en ejecución

En una copia del paquete de prueba de Windows, compila [playback.dart](../tools/windows_graphics/playback.dart) como entrada de Flutter en release con la misma definición de identidad de YouTube que en [build-windows.ps1](../scripts/build-windows.ps1). Pon un clip H.264 SDR local y silencioso llamado `test.mp4` junto al ejecutable. Usa una fuente 16:9 de 360p o 720p, 24 fps y 24 segundos. Ejecuta únicamente esta copia de diagnóstico, que usa preferencias temporales.

| Argumentos | Comprobación |
| --- | --- |
| `off` | Decodificador por hardware, sin filtros. |
| `balanced --compatibility` | Control con las restricciones anteriores, por CPU. |
| `balanced --uhd --long` | Anime4K con textura UHD y vuelta al original. |
| `remaster --hardware --uhd --long --resize --covers` | Filtro neuronal, cambios de tamaño, 30 lecturas de color y salida con una animación activa. |

Guarda `playback.log` después de cada prueba. Además de comprobar la salida del proceso, busca `PASS`. Los puntos de control registran los dos servicios por separado y fallan si no pueden verificar ambos. El muestreo no acredita actividad continua entre lecturas. El indicador de vídeo web señala disponibilidad en el código. Para probar reproducción real en WebView2 utiliza la prueba local `--episode-web-probe` de la compilación habitual.

## Primera medición de referencia

En el [ensayo de Windows](https://github.com/SkContreras/eri/actions/runs/52091656389/job/161074080129), el comparador interrumpió la prueba real al confirmar que faltaba `vgk`. Las seis ejecuciones simuladas completaron la misma carga bajo Skia, sin precargas ni extracciones de color. Las 30 consultas periódicas tardaron en promedio unos 0,32 ms y la más lenta 0,42 ms. El cierre del reproductor local tardó entre 5,4 y 6,2 ms. La espera nativa adicional fue de 5,002 a 5,004 segundos.

Estas cifras describen una máquina virtual sin Vanguard. El control también terminó correctamente, por lo que esta muestra no permite atribuir el fallo a un motor o afirmar que la actualización lo haya resuelto en un equipo afectado.

## Comparación en un equipo afectado

1. Extrae el artefacto `sameeri-comparar-vanguard-windows-x64` completo en una carpeta con permiso de escritura.
2. Deja Vanguard en su estado habitual y abre `Comparar.exe` cuando esté activo. En [modo bajo demanda](https://www.riotgames.com/en/news/vanguard-on-demand) puede estar instalado y permanecer detenido. No cambies la configuración de seguridad.
3. Mantén visibles las ventanas. Se ejecutan dos rondas, la segunda en orden inverso. Cada prueba decodifica 30 portadas locales mientras se dibuja y se cambia el tamaño de la ventana. A continuación se reproduce un clip H.264 sintético local, se verifica la decodificación por software y se espera el cierre del reproductor y de las tareas nativas.
4. Consulta `resultados-vanguard-*/resumen.csv` y el `report.json` de cada ejecución. La herramienta no envía los resultados. Si se congela una prueba, el comparador espera hasta 90 segundos y cierra exclusivamente el proceso de diagnóstico que inició.

El modo normal exige que el controlador `vgk` esté ejecutándose en los puntos de control y que la política siga activa. El muestreo no garantiza que el estado se mantuviera entre lecturas. Si no se confirma el estado se registra `unconfirmed` y se detiene la comparación. Un resultado `passed` indica que terminó esa carga concreta. Los bloqueos intermitentes pueden tardar en aparecer.

En GitHub se usa `--simulate` para aplicar las restricciones de Sameeri sin instalar ni iniciar Vanguard. El informe mantiene por separado los estados reales consultados. Esta simulación sirve para probar el software y medir el trabajo del proceso. No reproduce la interacción con el controlador de Riot ni la GPU del equipo afectado.

El comparador usa un punto de entrada independiente y funciona sin perfil, credenciales, descargas ni permisos de administrador. Para probar la aplicación habitual, elige el artefacto **estable** y extrae también el ZIP interior. Los paquetes de la rama son de prueba y no se distribuyen por el actualizador.
