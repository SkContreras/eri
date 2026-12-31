# Primeras instalaciones de Eri

La unidad es una instalación que acepta participar al terminar el asistente en una versión de distribución. Un perfil adicional o una actualización conserva el mismo registro. La fecha corresponde a la primera recepción (UTC), que puede ser posterior al primer arranque si no había conexión. Si se borran los datos y se vuelve a aceptar, se cuenta una nueva instalación. Android TV queda fuera del asistente.

## Informe privado

Ejecuta estas consultas en el editor SQL del proyecto con una cuenta administradora.

~~~sql
select coalesce(sum(installations), 0) as total
from eri_metrics.daily_installs;

select received_on, platform, version, installations
from eri_metrics.daily_installs
order by received_on desc, platform, version;
~~~

Los clientes tienen permiso para notificar una instalación y carecen de acceso a los informes. El servidor admite avisos sin cuenta. El token evita contar dos veces el mismo aviso, pero no acredita que cada aviso proceda de un dispositivo físico distinto. Es una estimación voluntaria. No sirve para calcular descargas, usuarios activos ni conversiones exactas.

## Pruebas internas

- Las compilaciones de depuración y perfil quedan fuera. En compilaciones de distribución de prueba usa el argumento de Flutter `--dart-define=ERI_INTERNAL_BUILD=true` o deja desmarcada la casilla de participación.
- En Windows puedes crear un archivo vacío llamado .eri-exclude-installs en la carpeta de datos de Eri o en su carpeta superior. Por ejemplo, %APPDATA%\SkContreras\Sameeri\.eri-exclude-installs. La marca evita enviar avisos desde esa instalación.
- Para excluir una cuenta, un administrador añade su UUID a eri_metrics.excluded_accounts. La identidad se toma de la sesión autenticada. El próximo aviso autenticado de esa instalación la excluye también de los informes anteriores. Cerrar sesión no revierte la exclusión. Los UUID se administran fuera del repositorio.
- Si una instalación de pruebas nunca inicia sesión, deja la opción desactivada desde el principio. Una instalación totalmente anónima no se puede atribuir a una cuenta.
