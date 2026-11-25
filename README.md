# Onda 1.1: tu música de Telegram en el iPhone

## Novedades de la versión 1.1

- **Pestaña Configuración** (en lugar de la pestaña Telegram). Desde ahí manejas:
  - tu cuenta de Telegram y tus chats;
  - reproducción, ecualizador y letras;
  - duplicados y canciones quitadas;
  - apariencia, YouTube y almacenamiento (incluye el botón **Aligerar la app**).
- **No repetir canciones**: si una canción está repetida en el mismo chat o en chats distintos, solo se muestra y se reproduce una vez.
- **Buscador de duplicados** (Configuración › Biblioteca): compara las versiones lado a lado (álbum, artistas, duración, calidad, peso y chat). Toca la portada de la que quieres conservar y las demás se quitan.
- **Selección múltiple** en canciones, artistas, álbumes, playlists y descargas. Con varias seleccionadas puedes descargar, dar Me gusta, agregar a playlist, quitar descargas o eliminar.
- **Filtros y orden** en Canciones:
  - Filtros: favoritas, descargadas, duplicadas y sin escuchar.
  - Orden: fecha de adición, más o menos escuchadas, título, artista, álbum, género y duración.
- **Letras sincronizadas** en el reproductor (botón 💬): siguen el tiempo de la canción y puedes tocar una línea para saltar ahí. La letra se descarga junto con la canción; se guarda comprimida y pesa pocos KB.
- **Administrar letras y descargas**: borrar todas, por grupo (chat, artista, álbum o playlist) o una por una.
- **Favoritas ❤️**: con tu primera favorita se crea la playlist «Favoritas». Cada favorita se descarga sola, con su letra, para escucharla sin conexión.
- **Más escuchadas**: cuando tengas 20 canciones escuchadas 6 veces o más, aparece en Inicio una tarjeta para crear esa playlist. Le pones nombre y portada; si no eliges portada, se usa tu foto de perfil.
- **Portadas de playlist**: puedes subir una foto. Si no subes ninguna, se usa tu foto de perfil.
- **Foto de perfil nítida**: se toma la de Telegram y se actualiza sola cuando la cambias. También puedes subir otra.
- **Abrir chats en Telegram**: en Configuración › Telegram, toca el nombre de un chat de «Chats con tu música».
- **Modo compacto y tamaño de letra** (Configuración › Apariencia), además del tema claro u oscuro.
- **Columnas con pellizco**: en Biblioteca › Agregadas recientemente, pellizca la cuadrícula para cambiar entre 2 y 4 columnas.
- **Solo audio**: de tus chats se toman solo los audios. Videos (MP4), fotos y otros archivos se ignoran. Los audios OGG, Opus o WMA, que el iPhone no reproduce, se omiten y la app te avisa.
- **Pestaña YouTube**:
  - Busca música y te da recomendaciones según tus artistas más escuchados del mes.
  - Puedes ver los resultados en cuadrícula, lista o cuadrícula grande.
  - Los videos se reproducen con el reproductor oficial de YouTube.
  - Puedes mandar el enlace a tu chat de Telegram o guardarlo para después.
  - Para usarla, necesitas una clave gratuita de YouTube (ver abajo).

---

## Cómo actualizar tu app (ya tienes el repositorio en GitHub)

1. Descomprime **Onda.zip** en tu computadora.
2. En tu repositorio de GitHub, toca **Add file › Upload files**.
3. Arrastra la carpeta **Onda**, el archivo **project.yml** y **README.md**. Ponlos en el mismo lugar donde subiste la primera versión. Los archivos con el mismo nombre se reemplazan, y el archivo de compilación que creaste a mano se queda como está.
4. Toca **Commit changes**. La compilación empieza sola (pestaña **Actions**). Si no empieza, toca **Run workflow**.
5. Descarga el nuevo **Onda.ipa** e instálalo con Sideloadly encima de la versión anterior. Tus canciones, descargas y playlists se conservan.

> Si la compilación sale con ❌, abre el paso en rojo, copia las líneas que dicen `error:` y mándamelas.

---

## Clave de YouTube (gratis, para la pestaña YouTube)

1. Entra a **https://console.cloud.google.com** con tu cuenta de Google.
2. Crea un proyecto, por ejemplo «Onda».
3. Busca **YouTube Data API v3** y toca **Habilitar**.
4. Ve a **Credenciales › Crear credenciales › Clave de API** y copia la clave (empieza con `AIza…`).
5. En la app, ve a **Configuración › YouTube**, pega la clave y toca **Probar clave**.

La cuota gratuita alcanza para unas 100 búsquedas al día. Las recomendaciones se guardan 12 horas para ahorrarla.

---

## Primera instalación (si empiezas de cero)

1. **Claves de Telegram**: entra a https://my.telegram.org › *API development tools*. Crea una app y copia el `api_id` y el `api_hash`.
2. **Compilar el .ipa**: sube este proyecto a un repositorio de GitHub. Crea el archivo `.github/workflows/compilar-ipa.yml` con el contenido de `COPIA-compilar-ipa.yml`. Después ve a **Actions › Compilar IPA › Run workflow** y descarga **Onda-ipa**.
3. **Instalar**: usa **Sideloadly** (https://sideloadly.io) con tu Apple ID. En el iPhone, confía en tu Apple ID en *Ajustes › General › VPN y gestión de dispositivos* y activa el *Modo de desarrollador*. Con un Apple ID gratuito, la app se vuelve a firmar cada 7 días.
4. **Usar**: abre **Configuración › Telegram**, inicia sesión y elige el chat donde guardas tu música.

## Notas

- Las letras vienen de LRCLIB, una base de datos abierta. Si una canción no tiene letra ahí, la app te lo indica.
- El género se lee de las etiquetas del archivo cuando descargas la canción.
- Quitar una canción de Onda no la borra de Telegram. Puedes restaurarla en Configuración › Canciones quitadas.
- Formatos compatibles: MP3, M4A/AAC, FLAC, WAV, AIFF, ALAC, CAF, AC3 y AMR.
