# Capture Gaming

**Xbox Remote Play y HDMI en el Mac · Apple Silicon · macOS 26 o posterior**

[Descargar la última versión](https://github.com/Albeertiitooo/capture-gaming/releases/latest) · [Guía de uso](LEEME.txt) · [Cambios de la versión 0.4](docs/v0.4.md)

Capture Gaming muestra la imagen de tu consola en el Mac y permite comparar el vídeo directo con la interpolación de movimiento. La versión 0.4 incorpora un cliente Xbox experimental que recibe el vídeo por WebRTC sin capturar otra ventana.

## Instalación

1. En **Releases**, abre la versión más reciente y descarga el ZIP de **Assets** que empieza por `CaptureGaming-`. Los archivos automáticos *Source code* solo contienen fuentes.
2. Descomprime el ZIP y cierra las versiones anteriores.
3. Ejecuta `Instalar.command` o abre `Capture Gaming.app` desde la carpeta descomprimida. El instalador crea una carpeta por versión en `~/Downloads/Projects` y conserva las anteriores.

La app lleva firma local y no está notarizada por Apple. Si prefieres compilarla en tu Mac, sigue las instrucciones de desarrollo. El archivo `.sha256` permite comprobar la integridad del ZIP.

## Elige la entrada

| Entrada | Cómo se conecta | Mando y audio |
| --- | --- | --- |
| Xbox nativa | Inicio de sesión en Microsoft, selección de consola y WebRTC | Mando en Xbox o Mac. Sonido en la salida de macOS |
| USB | HDMI a MS2131 y USB al Mac | Mando en Xbox. Selecciona también la entrada USB de audio |
| Ventana | Selección de una ventana mediante ScreenCaptureKit | El cliente de origen gestiona mando y sonido |

Para la primera prueba nativa activa las funciones remotas de la Xbox y utiliza la misma red. Selecciona **Xbox nativa**, inicia sesión en Microsoft y elige **1080p HQ**. El botón **Jugar** puede despertar la consola. Si la imagen se corta, prueba **720p HQ**.

## Imagen y controles

Empieza en **Directo**. Activa **30 → 60** solo cuando el juego produzca unas 30 imágenes distintas por segundo. El modo puede añadir retraso y deformar texto u objetos en movimiento. Si la señal llega a 60 Hz, toma aproximadamente una de cada dos muestras sin comprobar si son duplicadas.

| Atajo | Acción |
| --- | --- |
| ⌘ K | Mostrar u ocultar controles |
| ⌘ I | Comparar Directo y 30 → 60 |
| ⇧ ⌘ D | Copiar el diagnóstico local |
| ⇧ ⌘ M | Silenciar la captura USB |

**Auto** intenta VideoToolbox y recurre a Flujo Metal si falla. **Apple** permite aislar el fallo. Con la imagen parada, usa **Ajustes → Probar Apple**. El tiempo de GPU y el RTT de red no miden el retardo completo desde el mando a la pantalla.

## Estado de las pruebas

La compilación local valida el receptor con vídeo sintético, el búfer estéreo y la creación de una oferta WebRTC con H.264, Opus y canales de datos. Quedan pendientes el inicio de sesión y la partida en una Xbox real, el audio por MS2131, la captura de ventana y la medición comparativa con OBS. No se ha confirmado la interpolación de Apple en este equipo.

## Privacidad

Cliente independiente sin afiliación con Microsoft. Completa el acceso únicamente en Microsoft. La sesión nativa conserva los tokens en memoria. Nunca incluyas códigos, tokens, diagnósticos sin revisar o capturas de la cuenta en commits. USB solicita cámara y, si usas audio, micrófono. La entrada de ventana comparte únicamente la ventana elegida.

## Desarrollo

Se necesitan Apple Silicon, macOS 26 o posterior y las herramientas de línea de comandos de Apple con Swift y SDK de macOS 26 o posterior.

```bash
git clone https://github.com/Albeertiitooo/capture-gaming.git
cd capture-gaming
./build.sh
open "Capture Gaming.app"
```

El primer build descarga WebRTC M157 y comprueba su SHA-256. Para crear y probar el ZIP local ejecuta `./scripts/package.sh`. Los artefactos quedan en `dist/`.

Los cambios van en commits de `main`. Para distribuir una actualización, cambia ambos números de versión en `Info.plist`, añade las notas en `docs/vX.Y.md`, confirma los cambios y ejecuta `./scripts/publish.sh` con GitHub CLI autenticada. El script comprueba la cuenta y la privacidad, genera la etiqueta, compila, prueba y publica el ZIP. Un commit por sí solo no genera un binario.

| Código | Responsabilidad |
| --- | --- |
| `Play.swift`, `Audio.swift` | Interfaz, captura y monitorización |
| `Native.swift`, `Bridge.swift`, `Core/` | Sesión Xbox y entrega de vídeo WebRTC |
| `Remote.swift` | Captura de ventana |
| `Video.swift`, `Motion.swift`, `Flow.swift`, `AppleTest.swift` | Renderizado, interpolación y diagnóstico |

## Créditos

Adaptaciones de [iGreenLight](https://github.com/andreencar/iGreenLight/tree/4ce8d13197eafbbc1e4caa9951bd72b62f96748e) y Greenlight bajo MIT. WebRTC procede de [stasel/WebRTC 157.0.0](https://github.com/stasel/WebRTC/releases/tag/157.0.0). Se conservan las [licencias y avisos](Licenses/).
