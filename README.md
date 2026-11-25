[README.md](https://github.com/user-attachments/files/35391624/README.md)
# Onda: tu música de Telegram en el iPhone

Onda es un reproductor con un diseño parecido al de Apple Music. Lee las canciones que guardas en un chat de Telegram para que las escuches, las descargues sin conexión y las organices en playlists.

## Qué hace

- **Telegram**: inicias sesión con tu número y eliges uno o varios chats (Mensajes guardados, un canal, un grupo…). La app lee los audios y los archivos de música que tengas ahí.
- **Reproducción**: puedes escuchar cualquier canción en streaming desde Telegram.
- **Sin conexión**: si descargas una canción, se reproduce sin Wi-Fi ni datos móviles. Las descargas también aparecen en la app Archivos › Onda › «Música sin conexión».
- **Reproductor completo**: portada grande, colores tomados de la portada, barra para adelantar, controles en la pantalla bloqueada y en el Centro de control, y botones de los audífonos.
- **Bluetooth y AirPlay**: el botón de salida del reproductor te deja elegir audífonos, una bocina Bluetooth o un equipo AirPlay.
- **Playlists**: puedes crearlas, renombrarlas, cambiar el orden de las canciones, quitar canciones y descargar una playlist completa.
- **Ecualizador de 10 bandas**: incluye 15 presets (Regional, Latina, Más graves, Voces…), preamplificador y presets propios que tú guardas.
- **Extras**: cola de reproducción («Reproducir a continuación»), modo aleatorio, repetir, temporizador para dormir, búsqueda y secciones Artistas y Álbumes.

---

## Paso 1. Consigue tus claves de Telegram (gratis, 2 minutos)

Telegram pide que cada app tenga su propia clave.

1. En el navegador, abre **https://my.telegram.org** e inicia sesión con tu número. El código te llega a tu app de Telegram.
2. Entra a **API development tools**.
3. Llena el formulario: en *App title* pon `Onda`, en *Short name* pon `onda123` y en *Platform* elige iOS. Dale a **Create application**.
4. Guarda el **api_id** (son números) y el **api_hash** (son letras y números). La app te los pedirá la primera vez.

> Tus claves y tu sesión solo se guardan en tu iPhone.

---

## Paso 2. Genera el archivo .ipa (sin necesidad de Mac)

Las apps de iPhone solo se compilan con las herramientas de Apple. GitHub presta Macs gratis en la nube para hacerlo.

1. Crea una cuenta gratis en **https://github.com**.
2. Crea un repositorio nuevo con el botón **New**. Llámalo `onda` y puedes dejarlo **Private**.
3. Toca **uploading an existing file** y arrastra **todo el contenido** de esta carpeta (`Onda`, `Support`, `project.yml`, `README.md`…). Luego toca **Commit changes**.
4. Revisa que exista el archivo `.github/workflows/compilar-ipa.yml`. Si no subió, porque las carpetas que empiezan con punto a veces quedan ocultas, haz esto:
   - Toca **Add file › Create new file**.
   - En el nombre escribe exactamente `.github/workflows/compilar-ipa.yml`.
   - Pega el contenido del archivo `COPIA-compilar-ipa.yml` y toca **Commit changes**.
5. Ve a la pestaña **Actions**, elige **Compilar IPA** y toca **Run workflow**.
6. Espera de 10 a 15 minutos hasta que salga la palomita verde ✅. Abre la ejecución y descarga **Onda-ipa** en la sección *Artifacts*. Al descomprimirlo tendrás **Onda.ipa**.

> Si sale una ❌, abre la ejecución, copia las líneas rojas que dicen `error:` y mándamelas. Te lo corrijo.

---

## Paso 3. Instala Onda.ipa en tu iPhone 12 Pro Max

Apple no deja instalar apps fuera de la App Store sin firmarlas. Para firmarla basta tu Apple ID normal.

### Opción A: Sideloadly (Windows o Mac, la más fácil)
1. Descarga Sideloadly desde **https://sideloadly.io**. En Windows también instala **iTunes** e **iCloud** desde la web de Apple, no desde la Microsoft Store.
2. Conecta el iPhone con cable y toca **Confiar** en el iPhone.
3. Arrastra **Onda.ipa** a Sideloadly, escribe tu Apple ID y toca **Start**.
4. En el iPhone, abre **Ajustes › General › VPN y gestión de dispositivos**, toca tu Apple ID y luego **Confiar**.
5. En iOS 16 o posterior, activa **Ajustes › Privacidad y seguridad › Modo de desarrollador** y reinicia el iPhone.

### Opción B: AltStore (https://altstore.io)
Funciona parecido. Instalas AltServer en la computadora, luego AltStore en el iPhone, y desde AltStore abres **Onda.ipa**.

### Importante: renovación cada 7 días
Con un Apple ID gratuito, la firma dura **7 días**. Pasado ese tiempo hay que volver a instalar la app con Sideloadly o AltStore. Tus canciones, descargas y playlists **no se borran** si la reinstalas encima. Sideloadly y AltStore pueden renovarla solos por Wi-Fi.
Con una cuenta de desarrollador de Apple de pago (99 USD al año), la firma dura un año.

---

## Paso 4. Úsala

1. Abre Onda y ve a la pestaña **Telegram**.
2. Pega tu **api_id** y tu **api_hash**, escribe tu número y luego el código que te llega a Telegram. Si tienes verificación en dos pasos, te pedirá también la contraseña.
3. Toca **Elegir chat de música** y marca el chat donde guardas tus canciones. Luego toca **Listo**.
4. La app sincroniza sola. Tus canciones aparecen en **Biblioteca**.
5. Para escuchar sin internet:
   - Para una canción: toca **…** y elige **Descargar**, o desliza la canción a la izquierda.
   - Para todo: en **Telegram** toca **Descargar todo para escuchar sin conexión**.
6. Para usar Bluetooth, empareja tus audífonos o bocina en **Ajustes › Bluetooth** del iPhone. Después, en el reproductor, toca el botón de salida (el triángulo con ondas) y elige el dispositivo.

### Ecualizador
En el reproductor toca el ícono de sliders. Ahí puedes:
- Activar el ecualizador y elegir un preset.
- Mover cada una de las 10 bandas.
- Guardar tu ajuste como preset propio. Para borrar un preset propio, mantén presionado su nombre.

El ecualizador sube un poco el margen de volumen automáticamente para que el sonido no se sature.

---

## Notas

- **Formatos**: se reproducen MP3, M4A/AAC, FLAC, WAV, AIFF y ALAC. Los archivos OGG u Opus pueden no funcionar porque iPhone no los soporta en este tipo de reproductor.
- La primera vez que escuchas una canción sin descargarla, tarda unos segundos en cargar porque baja de Telegram.
- La opción **Guardar sin conexión al reproducir** descarga automáticamente todo lo que escuches.

## Si tienes Mac (opcional)
```bash
brew install xcodegen
cd Onda
xcodegen generate
open Onda.xcodeproj
```
En Xcode, elige tu equipo en *Signing & Capabilities*, conecta el iPhone y presiona ▶︎.

## Estructura del código
- `Onda/Telegram`: conexión con Telegram mediante TDLib, la librería oficial.
- `Onda/Audio`: motor de audio (AVAudioEngine), ecualizador, cola y controles del sistema.
- `Onda/Core`: biblioteca, descargas, playlists y portadas.
- `Onda/Views`: pantallas en SwiftUI.
