# media_kit_video para Windows

Esta carpeta contiene el renderizador nativo de [media-kit/media-kit#1481](https://github.com/media-kit/media-kit/pull/1481) bajo [licencia MIT](LICENSE). Es una propuesta de la comunidad pendiente de integración en la versión publicada. La revisión fijada es [5fde2b5b1e120a87ab9888d74cb2d225ddc5053d](https://github.com/Carapacik/media-kit/tree/5fde2b5b1e120a87ab9888d74cb2d225ddc5053d/media_kit_video/windows).

La copia local añade la consulta `Sameeri.HasHardwareAdapter` al canal de vídeo. El gestor comprueba el adaptador que seleccionó Flutter y excluye WARP y Microsoft Basic Render Driver. Se omiten `.gitignore` y `.clang-format`. La licencia procede de `media_kit_video/LICENSE` en la misma revisión.

[La biblioteca de demostración anterior](../../store/prepare.py) combina esta implementación de Direct3D 11 con la interfaz Dart de `media_kit_video 2.0.1`. Los encabezados de libmpv 0.42.0 y la DLL se obtienen en [native_player.cmake](../../store/native_player.cmake). La edición comunitaria y [la compilación actual de Microsoft Store](../../store/stage_store.py) usan los parches de `windows/` sobre el complemento publicado.

Para actualizar el renderizador, revisa la licencia, los métodos y argumentos del canal de Flutter, las versiones del SDK y la prueba de reproducción en Windows. Cuando la versión publicada incluya el renderizador compatible, revisa si se puede retirar esta copia y su sustitución en el proyecto generado.
