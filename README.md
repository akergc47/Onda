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
