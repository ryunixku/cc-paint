# Garabato

A drawing app for kids and teenagers on the Mac. It takes the idea of Windows Paint and makes it friendlier, faster and harder to break. English and Spanish.

[En español](#en-español)

![The Garabato window with a drawing of Rio de Janeiro](docs/garabato.png)

*This picture was drawn in Garabato itself, with about 3,600 strokes and 6,000 clicks on the real window. [Full size](docs/rio.png)*

## Install it on another Mac

You need one file: `Garabato.dmg` (3 MB) from the [latest release](https://github.com/ryunixku/cc-paint/releases/latest). It works on macOS 12 Monterey or later, on Apple silicon and Intel Macs. To make it yourself from the source code, run `scripts/build.sh`.

1. Copy `Garabato.dmg` to the other Mac. **A USB stick is easiest**, because then macOS normally asks nothing.
2. Open it and drag **Garabato** onto **Applications**.
3. Open Garabato from the Applications folder.

If the file arrived over the internet, by email or by AirDrop, macOS will not open the app the first time, because it does not come from the App Store. Do this once:

1. In the message, click **Done** (not Move to Trash).
2. Open **System Settings > Privacy & Security** and scroll down to Security.
3. Click **Open Anyway** and enter the Mac's password.

The same steps, with pictures and in both languages, are in the Help file inside the disk image. In Terminal, `xattr -dr com.apple.quarantine /Applications/Garabato.app` does the same.

## What it can do

- **Draw:** 10 brushes (paint, marker, crayon, watercolor, spray, oil, ink pen, glow, rainbow, sparkle), a pencil, a pixel pencil and an eraser. Mirrors and a steady hand option are one click away.
- **Build:** 33 shapes, 24 stickers, text in any font, and fills with one color or two. Shapes and stickers can be moved, resized and turned until you click somewhere else. Text can be moved, and its font, size and color changed.
- **Edit:** select, copy, paste, crop, resize, rotate, flip. Photos can be dropped onto the page.
- **Never lose work:** undo goes back hundreds of steps, also inside a photo or text that is still being placed. After a crash or a flat battery the drawing comes back by itself. Drawings closed without saving stay in **File > Lost Drawings** for a month.
- **Language:** follows the Mac. The globe button switches between English and Spanish at any time.

## Windows Paint files

| File | What happens |
| --- | --- |
| PNG, JPEG, BMP (every kind Paint writes), GIF, TIFF | Opens, and Save writes back to the same file in the same format. Photos keep their date and camera details |
| `.paint` projects from Windows 11 | Opens with the layers merged into one picture, as a copy. The project is never changed |
| HEIC, WebP, ICO, PDF (first page), animated GIF, pictures with see-through areas, 16-bit and print (CMYK) pictures | Opens as a copy, so the original keeps what a flat drawing cannot hold |

Everything Garabato saves is an ordinary PNG, JPEG, BMP, GIF or TIFF that Windows Paint opens. New drawings use 96 dots per inch like Paint does, so they come out the same size in Word.

These formats were checked against a second, independent program and against the published specifications, not in Windows Paint itself. Microsoft has not published the `.paint` format; the reader follows the open standards it is built on and was tested with a real file. If Paint ever writes something it does not know, Garabato says so and suggests saving a PNG.

## For developers

```sh
scripts/build.sh          # dist/Garabato.app and dist/Garabato.dmg, for Apple silicon and Intel
swift run Garabato        # run it from here
swift test                # engine, file formats, language, safety and random-use tests
```

| Folder | Contents |
| --- | --- |
| `Sources/PixelCore` | Brushes, fills and blending in C |
| `Sources/GarabatoKit` | Engine, file formats, canvas, tools and interface in Swift |
| `Sources/Garabato` | The app's `main` |
| `Sources/GarabatoRobot` | Development only: works the real window with real mouse events |
| `Tests/Robot` | Scripts for the robot. `rio.py` draws the picture above |

Longer checks:

```sh
Tests/Robot/run.sh        # works the real window with real mouse events, under two minutes
MONKEY_RUNS=50 MONKEY_STEPS=300 swift test --filter Monkey    # random use; every undo must be exact
GARABATO_SPEED=1 swift test -c release -Xswiftc -enable-testing --filter Speed    # 2 for 12-megapixel pages

python3 Tests/Robot/rio.py /tmp/rio.png > /tmp/rio.jsonl      # draw the picture again
swift build -c release -Xswiftc -enable-testing --product GarabatoRobot
GARABATO_HOME=/tmp/garabato ROBOT_SCRIPT=/tmp/rio.jsonl .build/release/GarabatoRobot
```

With an Apple Developer account, `SIGN_ID` and `NOTARY_PROFILE` make `scripts/build.sh` sign and notarize the app. Then other Macs open it without asking.

---

# En español

Garabato es una app de dibujo para niños y adolescentes en la Mac. Toma la idea de Paint de Windows y la hace más fácil, más rápida y más difícil de romper. Está en español y en inglés.

## Instalarlo en otra Mac

Solo necesitas un archivo: `Garabato.dmg` (3 MB), de la [última versión](https://github.com/ryunixku/cc-paint/releases/latest). Funciona con macOS 12 Monterey o posterior, en Macs con chip de Apple o Intel. Para crearlo tú a partir del código, ejecuta `scripts/build.sh`.

1. Copia `Garabato.dmg` a la otra Mac. **Lo más fácil es una memoria USB**, porque así macOS normalmente no pregunta nada.
2. Ábrelo y arrastra **Garabato** a **Applications** (Aplicaciones).
3. Abre Garabato desde la carpeta Aplicaciones.

Si el archivo llegó por internet, por correo o por AirDrop, macOS no abre la app la primera vez porque no viene de la App Store. Haz esto una sola vez:

1. En el aviso, haz clic en **Listo** (no en Mover al basurero).
2. Abre **Configuración del Sistema > Privacidad y seguridad** y baja hasta Seguridad.
3. Haz clic en **Abrir de todos modos** y escribe la contraseña de la Mac.

El archivo de Ayuda dentro del disco explica los mismos pasos con dibujos.

## Qué puede hacer

- **Dibujar:** 10 pinceles (pintura, marcador, crayón, acuarela, aerosol, óleo, pluma, neón, arcoíris y destellos), lápiz, lápiz de píxeles y goma. Los espejos y el pulso firme están a un clic.
- **Construir:** 33 figuras, 24 stickers, texto con cualquier tipo de letra y rellenos de uno o dos colores. Las figuras y los stickers se pueden mover, estirar y girar hasta que hagas clic en otro lugar. Al texto le puedes cambiar el lugar, la letra, el tamaño y el color.
- **Editar:** seleccionar, copiar, pegar, recortar, cambiar el tamaño, girar y voltear. También puedes soltar fotos sobre la hoja.
- **No perder nada:** puedes deshacer cientos de pasos, también en una foto o un texto que todavía estás acomodando. Si la Mac se apaga de golpe, el dibujo vuelve solo. Lo que cierres sin guardar queda un mes en **Archivo > Dibujos perdidos**.
- **Idioma:** usa el de la Mac. El botón del globo cambia entre español e inglés cuando quieras.

## Archivos de Paint de Windows

- **PNG, JPEG, BMP, GIF y TIFF:** se abren, se editan y se guardan en el mismo archivo y con el mismo formato. Las fotos conservan su fecha y los datos de la cámara.
- **Proyectos `.paint` de Windows 11:** se abren como copia, con las capas unidas. El original no cambia.
- **HEIC, WebP, ICO, PDF, GIF animados, imágenes con partes transparentes, de 16 bits o para imprenta (CMYK):** se abren como copia.

Todo lo que guarda Garabato es un archivo normal que Paint de Windows puede abrir.
