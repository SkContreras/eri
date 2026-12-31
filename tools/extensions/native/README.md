# Extractores de video de Eri

Cada archivo de `extensions/` se instala solo. Eri no importa módulos remotos. Los bloques delimitados por `// <eri:nombre>` se generan a partir de `tools/extensions/native/nombre.js`. Algunos fragmentos se insertan dentro de una clase o de un método.

1. Edita el fragmento común para cambiar un proveedor o la lógica compartida. Para cambios exclusivos de una página, edita su extensión fuera de los bloques.
2. Ejecuta `node tools/extensions/build_native.mjs` desde la raíz. El generador reproduce los bloques, comprueba la sintaxis, incrementa la revisión si cambia el contenido sin un cambio manual de versión y actualiza los SHA-256 en `index.json`. La extensión integrada de animación libre no figura en el índice y requiere una versión manual.
3. Ejecuta `node tools/extensions/build_native.mjs --check` y `node --test test/native_extractors.test.cjs test/url_source_adapters.test.cjs test/generic_url_source_adapter.test.cjs test/source_catalog_recovery.test.cjs test/verify_discover_ext.cjs`.
4. Publica los archivos generados y el índice en el mismo commit. Las tiendas consultan el índice de main. Las instalaciones existentes necesitan actualizar las extensiones.

## Organización

- `urls` y `media` validan la dirección y distinguen el reproductor de una fuente directa. El puerto 183 solo se utiliza para MP4 progresivo. El puerto 8161 se limita a la opción explícita de YourUpload en escritorio.
- `players`, `voe` y `selection` resuelven proveedores y conservan opciones manuales. `container` sigue el botón público de AnimeD23 y MyTsumi y separa los idiomas.
- `mirrors`, `legacy`, `list`, `priority`, `parsed` y `setting` comparten los adaptadores y ajustes de las páginas que usan el mismo formato de reproductor.

Al añadir un servidor, prueba un resultado válido y un fallo. Conserva el idioma y la opción web. Evita registrar enlaces temporales, credenciales o cookies. Verifica una muestra real por rangos o comprueba el manifiesto HLS antes de dar por válida la integración. Las pruebas de Node no cubren la decodificación en el reproductor de Eri.
