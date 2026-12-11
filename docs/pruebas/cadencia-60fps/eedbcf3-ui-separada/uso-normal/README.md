# Reproducción normal en ERI con Skia y UI separada

El episodio avanzó desde el inicio hasta el segundo 55, con un punto de reanudación guardado en el segundo 44 durante la reproducción. La misma salida de audio estéreo a 48 kHz estuvo activa y sin silenciar en ambos controles. ERI cerró con código 0 y confirmó la parada del motor de Flutter. [Progreso guardado](progreso.txt) · [Registro de arranque y cierre](arranque-y-cierre.log).

Esta comprobación usa el release probado en el [A/B de UI separada](../README.md), correspondiente al commit [`eedbcf3`](https://github.com/SkContreras/eri/commit/eedbcf3376f5d43988a57fbea9a33e3a46095883). Se abrió un episodio local desde Descargas con perfil temporal. La fuente era AV1 de 1920×1080 a 24 fps con audio AAC. Hyprland presentó la ventana flotante en XWayland a 60 Hz. ERI registró Skia, UI separada y EGL aislado.

La reproducción empezó al inicio. Un análisis previo del archivo fuente con `vidstabdetect` encontró movimiento coherente entre los segundos 42 y 46, dentro del tramo reproducido. Ese análisis del archivo se realizó antes de abrir ERI. Durante la reproducción se consultaron el dispositivo de audio y los puntos de reanudación del perfil temporal. En el arranque, Flutter registró avisos al ajustar el tamaño de la ventana antes de abrir el vídeo. La sesión se ejecutó con el reproductor habitual, sin sonda ni grabación de pantalla.

## Reproducción del ensayo

Los comandos auxiliares están calibrados a Hyprland y la geometría registrada. El segundo parámetro debe señalar el archivo `record.json` de una descarga MP4 completa. El script trabaja con una copia del archivo y del registro en un perfil temporal. Se verifica que el espacio de trabajo elegido esté vacío y que el proceso de ERI tenga el foco antes de enviar clics.

```bash
bash comandos/probar-episodio.sh /ruta/al/bundle /ruta/a/record.json salida 0
```

El episodio y el nombre de la descarga quedan en el equipo. La prueba verifica que ERI abre, reproduce y guarda el progreso, que la salida de audio se activa y que el cierre termina. Queda pendiente la comprobación visual del paneo en el monitor. El episodio de 24 fps sirve para la comprobación de uso normal y el A/B anterior aporta la medida interna a 60 fps.
