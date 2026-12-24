import Foundation

/// Interface text in English and Spanish. It follows the Mac's language unless one is chosen in the app.
public enum Language: String, CaseIterable {
    case en, es

    public private(set) static var current = detect()

    /// The language picked in the app, or `nil` to follow the Mac.
    static var chosen: Language? { UserDefaults.standard.string(forKey: "language").flatMap(Language.init) }

    /// Its own name, the same in every language.
    var name: String { self == .es ? "Español" : "English" }

    static func choose(_ l: Language?) {
        let d = UserDefaults.standard
        d.set(l?.rawValue, forKey: "language")
        // The system's own dialogs (open, save, print) read this when the app starts.
        if let l { d.set([l == .es ? "es-MX" : "en-US"], forKey: "AppleLanguages") } else { d.removeObject(forKey: "AppleLanguages") }
        current = detect()
    }

    private static func detect() -> Language {
        // Like the system does: the first of the user's languages that the app speaks.
        chosen ?? Locale.preferredLanguages.lazy.compactMap { Language(rawValue: String($0.prefix(2))) }.first ?? .en
    }
}

public func L(_ key: String) -> String {
    guard let t = table[key] else {
        assertionFailure("missing text: \(key)")
        return key
    }
    return Language.current == .es ? t.1 : t.0
}

public func L(_ key: String, _ args: CVarArg...) -> String { String(format: L(key), arguments: args) }

/// Used by the tests to make sure no text is missing in either language.
var allStrings: [String: (String, String)] { table }

private let table: [String: (String, String)] = [
    // Tools
    "tool.brush": ("Brush", "Pincel"),
    "tool.pencil": ("Pencil", "Lápiz"),
    "tool.eraser": ("Eraser", "Goma"),
    "tool.fill": ("Fill", "Rellenar"),
    "tool.shapes": ("Shapes", "Figuras"),
    "tool.text": ("Text", "Texto"),
    "tool.stickers": ("Stickers", "Stickers"),
    "tool.select": ("Select", "Seleccionar"),
    "tool.picker": ("Pick color", "Copiar color"),
    "tool.zoom": ("Zoom", "Lupa"),

    // One line of help for each tool
    "hint.brush": ("Press and drag to paint. Hold Shift for a straight line.", "Presiona y arrastra para pintar. Mantén Shift para una línea recta."),
    "hint.pencil": ("Press and drag to draw. Hold Shift for a straight line.", "Presiona y arrastra para dibujar. Mantén Shift para una línea recta."),
    "hint.eraser": ("Drag over anything to erase it.", "Arrastra sobre lo que quieras borrar."),
    "hint.fill": ("Click an area to fill it with color.", "Haz clic en una zona para llenarla de color."),
    "hint.fill.aim": ("Click an area to fill it. Press and drag to aim the blend.", "Haz clic en una zona para llenarla. Arrastra para dirigir la mezcla."),
    "hint.shapes": ("Drag to draw the shape. Then move it, stretch it or turn it.", "Arrastra para dibujar la figura. Luego muévela, estírala o gírala."),
    "hint.shapes.polygon": ("Click to place each corner. Click the first one again to finish.", "Haz clic para poner cada esquina. Haz clic en la primera para terminar."),
    "hint.shapes.line": ("Drag to draw the line. Then drag its dots to change it.", "Arrastra para dibujar la línea. Luego mueve sus puntos para cambiarla."),
    "hint.text": ("Click where you want to write.", "Haz clic donde quieras escribir."),
    "hint.text.edit": ("Type your text. Click outside when you are done.", "Escribe tu texto. Haz clic afuera cuando termines."),
    "hint.stickers": ("Click to place the sticker. Drag its corners to resize it.", "Haz clic para poner el sticker. Arrastra sus esquinas para cambiar el tamaño."),
    "hint.stickers.placed": ("Drag to move. Pull the dots to resize. Click somewhere else to add another one.", "Arrastra para mover. Jala los puntos para cambiar el tamaño. Haz clic en otro lugar para poner otro."),
    "hint.select": ("Drag around something to select it.", "Arrastra alrededor de algo para seleccionarlo."),
    "hint.picker": ("Click any color in the picture to use it.", "Haz clic en cualquier color del dibujo para usarlo."),
    "hint.zoom": ("Click to get closer. Right-click to move back.", "Haz clic para acercarte. Clic derecho para alejarte."),
    "hint.floating": ("Drag to move. Pull the dots to resize. Click outside when you are done.", "Arrastra para mover. Jala los puntos para cambiar el tamaño. Haz clic afuera al terminar."),

    // Brushes
    "brush.paint": ("Paint", "Pintura"),
    "brush.marker": ("Marker", "Marcador"),
    "brush.crayon": ("Crayon", "Crayón"),
    "brush.watercolor": ("Watercolor", "Acuarela"),
    "brush.spray": ("Spray", "Aerosol"),
    "brush.oil": ("Oil", "Óleo"),
    "brush.ink": ("Ink pen", "Pluma"),
    "brush.glow": ("Glow", "Neón"),
    "brush.rainbow": ("Rainbow", "Arcoíris"),
    "brush.sparkle": ("Sparkle", "Destellos"),
    "brush.pencil": ("Soft pencil", "Lápiz suave"),
    "brush.pixel": ("Pixel art", "Píxeles"),
    "brush.eraser": ("Eraser", "Goma"),

    // Options
    "option.size": ("Size", "Tamaño"),
    "option.mirror": ("Mirror", "Espejo"),
    "mirror.off": ("No mirror", "Sin espejo"),
    "mirror.sideways": ("2 sides", "2 lados"),
    "mirror.fourWay": ("4 sides", "4 lados"),
    "mirror.kaleidoscope": ("Star", "Estrella"),
    "option.steady": ("Steady hand", "Pulso firme"),
    "option.steady.help": ("Smooths out shaky lines", "Suaviza las líneas temblorosas"),
    "option.clearPage": ("Clear page", "Borrar todo"),
    "fill.solid": ("One color", "Un color"),
    "fill.blend": ("Blend", "Mezcla"),
    "fill.glow": ("Round blend", "Mezcla redonda"),
    "option.gaps": ("Stop at small gaps", "No salirse por huecos"),
    "option.gaps.help": ("Keeps the paint inside even when your outline is not fully closed", "La pintura se queda adentro aunque el contorno no esté bien cerrado"),
    "paint.outline": ("Outline", "Contorno"),
    "paint.filled": ("Solid", "Sólida"),
    "paint.both": ("Both", "Ambos"),
    "select.box": ("Box", "Cuadro"),
    "select.lasso": ("Freehand", "A mano"),
    "option.seeThrough": ("See-through white", "Blanco transparente"),
    "option.seeThrough.help": ("White parts of what you move will not cover the drawing", "Las partes blancas de lo que muevas no taparán el dibujo"),
    "action.selectAll": ("All", "Todo"),
    "action.copy": ("Copy", "Copiar"),
    "action.cut": ("Cut", "Cortar"),
    "action.paste": ("Paste", "Pegar"),
    "action.duplicate": ("Duplicate", "Duplicar"),
    "action.delete": ("Delete", "Borrar"),
    "action.crop": ("Crop", "Recortar"),
    "text.font": ("Font", "Letra"),
    "text.bold": ("Bold", "Negrita"),
    "text.italic": ("Italic", "Cursiva"),
    "text.underline": ("Underline", "Subrayado"),
    "text.background": ("Background", "Fondo"),
    "text.allFonts": ("All Fonts", "Todas las letras"),
    "text.rounded": ("Rounded", "Redondeada"),

    // Top bar
    "bar.new": ("New", "Nuevo"),
    "bar.open": ("Open", "Abrir"),
    "bar.save": ("Save", "Guardar"),
    "bar.undo": ("Undo", "Deshacer"),
    "bar.redo": ("Redo", "Rehacer"),
    "bar.insert": ("Add picture", "Poner imagen"),
    "bar.picture": ("Picture", "Imagen"),
    "bar.print": ("Print", "Imprimir"),
    "bar.share": ("Share", "Compartir"),

    // Colours
    "color.first": ("Color 1", "Color 1"),
    "color.second": ("Color 2", "Color 2"),
    "color.swap": ("Swap colors", "Cambiar colores"),
    "color.more": ("More colors", "Más colores"),
    "color.screen": ("Copy from screen", "Copiar de la pantalla"),
    "color.recent": ("Recent", "Recientes"),
    "color.light": ("light", "claro"),
    "color.dark": ("dark", "oscuro"),
    "color.gray": ("Gray", "Gris"),
    "color.black": ("Dark gray", "Gris oscuro"),
    "color.white.name": ("White", "Blanco"),
    "color.black.name": ("Black", "Negro"),
    "color.red": ("Red", "Rojo"),
    "color.orange": ("Orange", "Naranja"),
    "color.yellow": ("Yellow", "Amarillo"),
    "color.lime": ("Lime", "Verde limón"),
    "color.green": ("Green", "Verde"),
    "color.teal": ("Teal", "Turquesa"),
    "color.sky": ("Sky blue", "Celeste"),
    "color.blue": ("Blue", "Azul"),
    "color.purple": ("Purple", "Morado"),
    "color.pink": ("Pink", "Rosa"),
    "color.skin": ("Skin", "Piel"),
    "color.brown": ("Brown", "Café"),

    // Bottom bar
    "status.fit": ("See all", "Ver todo"),
    "status.zoomIn": ("Closer", "Acercar"),
    "status.zoomOut": ("Farther", "Alejar"),
    "status.pageSize": ("Change the size", "Cambiar el tamaño"),

    // Undo names
    "edit.brush": ("Brush Stroke", "trazo"),
    "edit.pencil": ("Pencil Line", "línea de lápiz"),
    "edit.eraser": ("Erase", "borrado"),
    "edit.fill": ("Fill", "relleno"),
    "edit.shape": ("Shape", "figura"),
    "edit.text": ("Text", "texto"),
    "edit.sticker": ("Sticker", "sticker"),
    "edit.move": ("Move", "movimiento"),
    "edit.paste": ("Paste", "pegado"),
    "edit.cut": ("Cut", "corte"),
    "edit.delete": ("Delete", "eliminación"),
    "edit.crop": ("Crop", "recorte"),
    "edit.resize": ("Resize", "cambio de tamaño"),
    "edit.rotate": ("Rotate", "giro"),
    "edit.flip": ("Flip", "volteo"),
    "edit.invert": ("Invert Colors", "inversión de colores"),
    "edit.gray": ("Black and White", "blanco y negro"),
    "edit.clear": ("Clear Page", "borrar todo"),

    // Menus
    "menu.about": ("About Garabato", "Acerca de Garabato"),
    "menu.language": ("Language (Idioma)", "Idioma (Language)"),
    "menu.language.auto": ("Same as This Mac", "Igual que esta Mac"),
    "menu.hide": ("Hide Garabato", "Ocultar Garabato"),
    "menu.hideOthers": ("Hide Others", "Ocultar otros"),
    "menu.showAll": ("Show All", "Mostrar todo"),
    "menu.quit": ("Quit Garabato", "Salir de Garabato"),
    "menu.file": ("File", "Archivo"),
    "menu.new": ("New…", "Nuevo…"),
    "menu.open": ("Open…", "Abrir…"),
    "menu.openRecent": ("Open Recent", "Abrir recientes"),
    "menu.clearRecent": ("Clear Menu", "Vaciar menú"),
    "menu.close": ("Close", "Cerrar"),
    "menu.save": ("Save", "Guardar"),
    "menu.saveAs": ("Save As…", "Guardar como…"),
    "menu.insert": ("Add Picture…", "Poner imagen…"),
    "menu.lost": ("Lost Drawings", "Dibujos perdidos"),
    "menu.lost.empty": ("Nothing here yet", "Todavía no hay nada"),
    "menu.lost.clear": ("Delete All", "Borrar todos"),
    "lost.clear.title": ("Delete all the lost drawings?", "¿Borrar todos los dibujos perdidos?"),
    "lost.clear.text": ("You won’t be able to get them back.", "Ya no podrás recuperarlos."),
    "menu.wallpaper": ("Use as Desktop Picture", "Usar como fondo de escritorio"),
    "menu.print": ("Print…", "Imprimir…"),
    "menu.edit": ("Edit", "Edición"),
    "menu.undo": ("Undo", "Deshacer"),
    "menu.redo": ("Redo", "Rehacer"),
    "menu.undoName": ("Undo %@", "Deshacer %@"),
    "menu.redoName": ("Redo %@", "Rehacer %@"),
    "menu.cut": ("Cut", "Cortar"),
    "menu.copy": ("Copy", "Copiar"),
    "menu.paste": ("Paste", "Pegar"),
    "menu.duplicate": ("Duplicate", "Duplicar"),
    "menu.delete": ("Delete", "Borrar"),
    "menu.selectAll": ("Select All", "Seleccionar todo"),
    "menu.deselect": ("Deselect", "No seleccionar nada"),
    "menu.emoji": ("Emoji & Symbols", "Emojis y símbolos"),
    "menu.picture": ("Picture", "Imagen"),
    "menu.resize": ("Resize…", "Cambiar tamaño…"),
    "menu.crop": ("Crop to Selection", "Recortar a la selección"),
    "menu.rotateLeft": ("Rotate Left", "Girar a la izquierda"),
    "menu.rotateRight": ("Rotate Right", "Girar a la derecha"),
    "menu.rotateHalf": ("Rotate Upside Down", "Poner de cabeza"),
    "menu.flipSideways": ("Flip Sideways", "Voltear de lado"),
    "menu.flipDown": ("Flip Top to Bottom", "Voltear de arriba a abajo"),
    "menu.invert": ("Invert Colors", "Invertir colores"),
    "menu.gray": ("Black and White", "Blanco y negro"),
    "menu.clear": ("Clear Page", "Borrar todo"),
    "menu.view": ("View", "Visualización"),
    "menu.zoomIn": ("Closer", "Acercar"),
    "menu.zoomOut": ("Farther", "Alejar"),
    "menu.actual": ("Actual Size", "Tamaño real"),
    "menu.fit": ("See All", "Ver todo"),
    "menu.grid": ("Grid", "Cuadrícula"),
    "menu.rulers": ("Rulers", "Reglas"),
    "menu.fullScreen": ("Full Screen", "Pantalla completa"),
    "menu.tools": ("Tools", "Herramientas"),
    "menu.bigger": ("Bigger", "Más grande"),
    "menu.smaller": ("Smaller", "Más chico"),
    "menu.swap": ("Swap Colors", "Cambiar colores"),
    "menu.window": ("Window", "Ventana"),
    "menu.minimize": ("Minimize", "Minimizar"),
    "menu.zoomWindow": ("Zoom", "Zoom"),
    "menu.help": ("Help", "Ayuda"),
    "menu.tips": ("Garabato Tips", "Consejos de Garabato"),

    // Sheets
    "sheet.new.title": ("Choose your paper", "Elige tu papel"),
    "sheet.new.wide": ("Screen", "Pantalla"),
    "sheet.new.letter": ("School sheet", "Hoja escolar"),
    "sheet.new.letterWide": ("Sheet, sideways", "Hoja acostada"),
    "sheet.new.square": ("Square", "Cuadrado"),
    "sheet.new.pixel": ("Pixel art", "Píxeles"),
    "sheet.new.custom": ("My own size", "Mi medida"),
    "sheet.create": ("Start drawing", "Empezar a dibujar"),
    "sheet.cancel": ("Cancel", "Cancelar"),
    "sheet.done": ("Done", "Listo"),
    "sheet.width": ("Width", "Ancho"),
    "sheet.height": ("Height", "Alto"),
    "sheet.pixels": ("pixels", "píxeles"),
    "sheet.resize.title": ("Change the size", "Cambiar el tamaño"),
    "sheet.resize.stretch": ("Resize the drawing", "Agrandar o achicar el dibujo"),
    "sheet.resize.paper": ("Resize only the paper", "Cambiar solo el papel"),
    "sheet.resize.keep": ("Keep proportions", "Mantener proporciones"),
    "sheet.apply": ("Change size", "Cambiar tamaño"),

    // Saving
    "save.format": ("Kind of file", "Tipo de archivo"),
    "save.png": ("PNG: best for drawings", "PNG: lo mejor para dibujos"),
    "save.jpeg": ("JPEG: best for photos", "JPEG: lo mejor para fotos"),
    "save.bmp": ("BMP: Windows bitmap", "BMP: mapa de bits de Windows"),
    "save.gif": ("GIF: up to 256 colors", "GIF: hasta 256 colores"),
    "save.tiff": ("TIFF: for printing", "TIFF: para imprimir"),
    "save.note": ("Windows Paint can open all of these.", "Paint de Windows puede abrir todos estos."),
    "doc.untitled": ("My drawing", "Mi dibujo"),
    "doc.rescued": ("Rescued drawing", "Dibujo rescatado"),
    "doc.copy": ("%@ copy", "%@ copia"),

    // Messages
    "close.title": ("Save “%@”?", "¿Guardar “%@”?"),
    "close.text": ("If you don’t, you can still find it for a month in File, Lost Drawings.", "Si no lo haces, podrás encontrarlo durante un mes en Archivo, Dibujos perdidos."),
    "close.dontSave": ("Don’t Save", "No guardar"),
    "crop.need.title": ("First select the part you want to keep", "Primero elige la parte que quieres conservar"),
    "crop.need.text": ("Drag a box around it, then press Crop.", "Arrastra un cuadro alrededor y luego presiona Recortar."),
    "ok": ("OK", "OK"),
    "rescued.title": ("Your drawing is safe", "Tu dibujo está a salvo"),
    "rescued.text": ("Garabato closed before you could save, so we brought your drawing back. Save it when you are ready.",
                     "Garabato se cerró antes de que guardaras, así que recuperamos tu dibujo. Guárdalo cuando quieras."),
    "error.unreadable": ("This picture could not be opened", "No se pudo abrir esta imagen"),
    "error.unreadable.help": ("The file may be damaged, or it may not be a picture.", "El archivo puede estar dañado o no ser una imagen."),
    "error.paintProject": ("This Paint project could not be opened", "No se pudo abrir este proyecto de Paint"),
    "error.paintProject.help": ("On the PC, open it in Paint and choose File, Save as, PNG picture. Then open that picture here.",
                                "En la PC, ábrelo en Paint y elige Archivo, Guardar como, Imagen PNG. Luego abre esa imagen aquí."),
    "error.tooLarge": ("This picture is too big", "Esta imagen es demasiado grande"),
    "error.tooLarge.help": ("Try a smaller version of it.", "Prueba con una versión más pequeña."),
    "error.couldNotWrite": ("The drawing could not be saved", "No se pudo guardar el dibujo"),
    "error.couldNotWrite.help": ("Check that there is free space, or choose another folder.", "Revisa que haya espacio libre o elige otra carpeta."),

    // Tips window
    "tips.title": ("Garabato Tips", "Consejos de Garabato"),
    "tips.1": ("Made a mistake? Press ⌘Z as many times as you need.", "¿Te equivocaste? Presiona ⌘Z todas las veces que quieras."),
    "tips.2": ("Each row of colors goes from light to dark. Use the neighbors for light and shadow.", "Cada fila de colores va de claro a oscuro. Usa los vecinos para luces y sombras."),
    "tips.3": ("Right-click a color to make it color 2. Shapes and blends use both colors.", "Haz clic derecho en un color para que sea el color 2. Las figuras y mezclas usan los dos."),
    "tips.4": ("Hold Shift for straight lines, perfect circles and perfect squares.", "Mantén Shift para líneas rectas, círculos perfectos y cuadrados perfectos."),
    "tips.5": ("Pinch, or hold ⌘ and scroll, to zoom. Hold Space and drag to move around.", "Pellizca, o mantén ⌘ y desplázate, para acercarte. Mantén Espacio y arrastra para moverte."),
    "tips.6": ("Drop a photo on the page to add it to your drawing.", "Suelta una foto en la página para ponerla en tu dibujo."),
    "tips.7": ("Closed without saving? Look in File, Lost Drawings.", "¿Cerraste sin guardar? Busca en Archivo, Dibujos perdidos."),
]
