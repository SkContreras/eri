# Recomendaciones de Inicio

## Separación de responsabilidades

- `TasteProfileBuilder` transforma biblioteca, historial, reproducción medida, notas y votos en una instantánea inmutable. No realiza I/O ni depende de un widget.
- `HomeRecommendationService` coordina las lecturas, la identidad de los títulos, la obtención de candidatos y la verificación de destinos. La interfaz conserva el control de su ciclo de vida y de la presentación.
- `CandidatePoolService` obtiene candidatos con transporte y caché inyectables, un presupuesto de red y comprobaciones de permisos.
- `RecommendationService.rank` puntúa candidatos localmente y `RecommendationConfig` reúne los pesos y límites ajustables.

## Señales

| Evidencia | Política predeterminada |
|---|---|
| Guardado sin ver | 0.75 |
| Guardado con evidencia de reproducción o valoración | Puede aportar 6; una opinión negativa impide que el guardado la anule |
| Pulgar arriba o selección explícita de gustos | 6, sin duplicar el bono por estar guardado |
| Pulgar abajo vigente | −6; prevalece sobre señales positivas anteriores |
| Serie completada con cobertura comprobada | 3 de señal implícita |
| Abandono | −1.5 con decaimiento temporal, salvo like explícito vigente |
| Valoración inferior a 5 | Señal negativa; ni guardar ni completar la convierte en positiva |
| Ocultar temporalmente | Exclusión durante siete días, sin aprender rechazo |

Las señales implícitas tienen una semivida de 90 días. Las notas y los votos explícitos se conservan. Las acciones por ID no se transfieren a otra temporada por compartir alias. Un voto nuevo resuelve las acciones heredadas por título correspondientes; los votos dirigidos a otros IDs permanecen intactos.

## Afinidad y ranking

Los vectores incluyen géneros y tags seguros, y rasgos suaves de formato, década, rango de episodios y estudio de animación. El formato y otros rasgos amplios desempatan sin dominar los tags. Se mantiene el filtro de spoilers.

El perfil positivo y el negativo se construyen por separado. La afinidad resta una penalización negativa de hasta 0.5, amortiguada por `n / (n + 2)`, donde `n` cuenta obras negativas distintas. La magnitud de la evidencia distingue un abandono de un dislike. El componente negativo atenúa los géneros a 0.15 y los rasgos de contexto a 0.05; los tags específicos conservan el peso completo. La atenuación se aplica después de considerar las normas, para que un vector de un único género no recupere artificialmente toda su fuerza al normalizarse.

La mezcla predeterminada es 0.60 de afinidad, 0.25 de apoyo comunitario y 0.15 de calidad con un prior de votos. La afinidad admite valores negativos y un perfil compuesto solo por negativos también puede penalizar candidatos. Sin señales se usa calidad como inicio frío. Los candidatos se puntúan antes de aplicar el límite de resultados; el orden de llegada desde los distintos pools no decide quién puede competir.

La selección diversa usa MMR. Al renovar se sustituyen uno o dos representantes por otros gustos positivos cuando hay suficientes semillas, y se rotan páginas públicas y de afinidad. Con un catálogo o perfil pequeño puede haber repeticiones: renovar no garantiza que AniList tenga candidatos inéditos.

## Candidatos, identidad y frecuencias

Se utilizan hasta cinco semillas representativas para recomendaciones comunitarias. El pool añade tendencias sin limitarse a series en emisión, populares y hasta tres búsquedas de afinidad —preferentemente dos tags y un género— con `SCORE_DESC` y puntuación mínima predeterminada de 60. Las familias de candidatos se intercalan antes de pedir sus descriptores.

La hidratación del perfil intenta hasta veinte títulos distintos. Los IDs ya reconocidos se consultan en lotes y su metadata se reutiliza desde disco. La búsqueda textual conserva los candidatos, vuelve a decidir con aliases, año y número de episodios, y rechaza ambigüedades. Un título traducido solo puede reconocerse si existe evidencia suficiente en sus aliases, en la ficha local o en una identidad ya vinculada; no se inventan traducciones ni se elige una temporada por aproximación insegura.

La referencia de frecuencia es pública e independiente del perfil: recorre cinco décadas y tres offsets ordenados por popularidad, con hasta 300 registros. Se persisten únicamente conteos agregados de rasgos y de documentos, no los títulos de esa muestra. Sigue siendo una muestra, no una representación exhaustiva del catálogo de AniList.

## Caché y privacidad

El pool persiste en la caché lazy existente, con una hora de frescura, cinco minutos para resultados parciales y hasta un día de retención. Una caída completa no renueva la fecha de un pool antiguo. La clave depende de las consultas efectivas, las semillas, los filtros y la página de renovación.

Una instantánea pequeña de las tarjetas se asocia a una huella del perfil, idioma, fuentes y filtros. No reutiliza tarjetas de otra configuración. Los contadores del proceso y la fecha diaria solo invalidan el trabajo en memoria: no impiden reutilizar una instantánea reciente al reiniciar o cruzar medianoche.

El consentimiento explica que AniList puede recibir hasta veinte nombres para identificar el perfil, IDs conocidos y hasta tres géneros o tags derivados. Las consultas son acotadas; no se envían las notas, la cobertura de reproducción, las URLs de las extensiones ni los contadores de clics. Los contadores locales guardan únicamente motivo y acción, sin nombres, URLs ni una cronología individual. La revocación invalida trabajos pendientes, cancela solicitudes y elimina cachés y actividad adicional según la política existente; una reactivación rápida no autoriza escrituras iniciadas bajo el permiso anterior.

## Evaluación local

**Ajustes → Avanzado → Diagnóstico → Recomendaciones → Evaluar con mis valoraciones** usa la instantánea de la última ejecución de Inicio. Reserva hasta tres de los últimos títulos con valoración de al menos 8, elimina sus señales por ID y por todos sus aliases, y elimina sus enlaces como semillas comunitarias. Después introduce sus descriptores en el mismo conjunto de candidatos para todas las configuraciones.

- **Hit@10:** 1 si recupera al menos un título reservado entre los primeros diez; 0 si no recupera ninguno.
- **Recall@10:** proporción de títulos reservados recuperada.
- **nDCG@10:** premia que los títulos reservados aparezcan antes, con relevancia binaria.

Las variantes reponderan el perfil desde la misma evidencia local. «Guardados fuertes, sin rechazo» compara esos pesos anteriores; no reproduce cada detalle de una implementación histórica. Si no existen objetivos reconocidos, quedan menos de dos señales de contexto o el conjunto contiene menos de veinte candidatos, las métricas se muestran sin calcular para evitar resultados triviales.

Esta evaluación es retrospectiva y usa metadata y candidatos actuales. No constituye un backtest temporal completo, no mide la cobertura de recuperación de candidatos y no demuestra una mejora estadística para todas las personas. Los contadores de interacción ayudan a observar qué motivos se abren o descartan, pero un clic por sí solo no se convierte en un like.

## Verificación

Las pruebas cubren pesos, perfiles negativos, invariantes, rotación de representantes, candidatos de nicho, caché tras reiniciar, cancelación de permisos, identidad ambigua, reponderación y retirada de objetivos del entrenamiento. El flujo `Verificar recomendaciones` las ejecuta en Linux y Windows.
