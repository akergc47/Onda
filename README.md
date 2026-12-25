# Onda

Reproductor de música para iPhone. Las canciones se guardan en el teléfono y suenan sin internet.

## Instalar

Fuente para **SideStore / AltStore** (instala y actualiza sola):

    https://github.com/akergc47/Onda/releases/latest/download/altstore-source.json

Archivo `.ipa` directo:

    https://github.com/akergc47/Onda/releases/latest/download/Onda.ipa

Estos enlaces funcionan solo si el repositorio es **público**.

Instala encima de la versión anterior (sin borrarla) para conservar tu música.

## Agregar música

En **Configuración › Agregar música**:

- **Desde Archivos**: canciones, carpetas y playlists `.m3u`.
- **Desde la app Música**: copia las que no estén protegidas; las protegidas suenan con el reproductor de Apple.
- **Enlace directo** a un archivo de audio (tu servidor o nube, o descargas libres).
- **Desde la computadora**: copia archivos a la carpeta de Onda y toca «Buscar archivos copiados a Onda».

FLAC, WAV y archivos muy pesados se guardan en AAC (160 o 256 kbps, o sin convertir).

No descarga de YouTube, Spotify ni Apple Music protegido.

## Compilar

Cada cambio en `main` compila la app y publica una versión en Releases.

## Explorar e importar (2.1)

- **Explorar**: busca canciones, álbumes y artistas. Con Apple Music suenan completas; sin suscripción, 30 s.
- **Libre**: discos con licencia Creative Commons (Internet Archive) que sí se pueden descargar.
- **Configuración › Agregar música**: lee tu biblioteca de la app Música o de Spotify (cuenta Premium con tu propio Client ID, o un CSV de Exportify).

## 2.2

- Las canciones en línea se escuchan completas en el reproductor oficial de YouTube (opcional: tu clave gratuita en Configuración › Reproducción en línea).
- Ya no usa la biblioteca ni la suscripción de Apple Music.
- Playlists: portada con 4 canciones y botón para descargar lo que tiene licencia libre.

## Onda 2.3: widget «Reproduciendo ahora»

Widget grande con portada, anterior / pausa / siguiente y la cola (hasta 20 canciones, de 5 en 5, con flechas). La cola solo lista lo que suena dentro de Onda (descargado o música libre).

Al instalar con SideStore o AltStore elige **conservar las extensiones** (Keep App Extensions). Luego, en la pantalla de inicio: mantén presionado → **+** → Onda → widget grande.
