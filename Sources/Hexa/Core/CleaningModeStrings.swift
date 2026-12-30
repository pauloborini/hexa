// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation

/// Strings for Cleaning Mode; its name lives in `Strings.cleaningMenuItem` and
/// its hub description in the hub catalog. Same contract as the other
/// FeatureStrings structs: memberwise init in declaration order, one static
/// per language.
struct CleaningModeStrings {
    let caption: String
    let exitFormat: String
    let limits: String
    let start: String
    let overlayTitle: String
    let overlayExitFormat: String
    let overlayHolding: String
    let overlayRemaining: String
    let needsAccessibility: String
    let secureInput: String
    let failed: String
}

extension FeatureStrings {
    static func cleaningMode(_ language: AppLanguage) -> CleaningModeStrings {
        switch language {
        case .enUS: return .enUS
        case .ptBR: return .ptBR
        case .tr: return .tr
        case .ru: return .ru
        case .es: return .es
        case .sk: return .sk
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        case .uk: return .uk
        }
    }
}

extension CleaningModeStrings {
    static let enUS = CleaningModeStrings(
        caption: "Locks the keyboard, trackpad and mouse and turns every display black, so you can clean without triggering anything.",
        exitFormat: "To leave, hold Esc and Return for %1$d seconds. It also ends on its own after %2$d minutes, or if the Mac sleeps or locks.",
        limits: "The power button and Touch ID keep working: macOS does not let any app lock them.",
        start: "Start Cleaning Mode",
        overlayTitle: "Cleaning Mode is on",
        overlayExitFormat: "Hold Esc and Return for %d seconds to leave",
        overlayHolding: "Keep holding…",
        overlayRemaining: "Ends on its own in",
        needsAccessibility: "Locking the keyboard, trackpad and mouse needs Accessibility access.",
        secureInput: "Another app is protecting a password field, so the keyboard cannot be locked now. Close that field and try again.",
        failed: "The keyboard and mouse could not be locked. Nothing was changed."
    )

    static let ptBR = CleaningModeStrings(
        caption: "Bloqueia teclado, trackpad e mouse e deixa todas as telas pretas, para você limpar sem acionar nada.",
        exitFormat: "Para sair, segure Esc e Return por %1$d segundos. O modo também termina sozinho depois de %2$d minutos, ou se o Mac repousar ou for bloqueado.",
        limits: "O botão de ligar e o Touch ID continuam funcionando: o macOS não permite que um app os bloqueie.",
        start: "Iniciar modo de limpeza",
        overlayTitle: "Modo de limpeza ativado",
        overlayExitFormat: "Segure Esc e Return por %d segundos para sair",
        overlayHolding: "Continue segurando…",
        overlayRemaining: "Termina sozinho em",
        needsAccessibility: "Bloquear teclado, trackpad e mouse exige acesso de Acessibilidade.",
        secureInput: "Outro app está protegendo um campo de senha, então o teclado não pode ser bloqueado agora. Feche esse campo e tente de novo.",
        failed: "Não foi possível bloquear o teclado e o mouse. Nada foi alterado."
    )

    static let tr = CleaningModeStrings(
        caption: "Klavyeyi, izleme dörtgenini ve fareyi kilitler ve tüm ekranları karartır; böylece hiçbir şeyi tetiklemeden temizlik yapabilirsiniz.",
        exitFormat: "Çıkmak için Esc ve Return tuşlarını %1$d saniye basılı tutun. %2$d dakika sonra veya Mac uyur ya da kilitlenirse kendiliğinden de biter.",
        limits: "Güç düğmesi ve Touch ID çalışmaya devam eder: macOS hiçbir uygulamanın bunları kilitlemesine izin vermez.",
        start: "Temizleme Modunu başlat",
        overlayTitle: "Temizleme Modu açık",
        overlayExitFormat: "Çıkmak için Esc ve Return tuşlarını %d saniye basılı tutun",
        overlayHolding: "Basılı tutmaya devam edin…",
        overlayRemaining: "Kendiliğinden bitmesine kalan",
        needsAccessibility: "Klavyeyi, izleme dörtgenini ve fareyi kilitlemek için Erişilebilirlik izni gerekir.",
        secureInput: "Başka bir uygulama bir parola alanını koruyor, bu yüzden klavye şu anda kilitlenemez. O alanı kapatıp yeniden deneyin.",
        failed: "Klavye ve fare kilitlenemedi. Hiçbir şey değiştirilmedi."
    )

    static let ru = CleaningModeStrings(
        caption: "Блокирует клавиатуру, трекпад и мышь и затемняет все дисплеи, чтобы при чистке ничего не сработало.",
        exitFormat: "Чтобы выйти, удерживайте Esc и Return %1$d с. Режим также завершится сам через %2$d мин или если Mac уснет или будет заблокирован.",
        limits: "Кнопка питания и Touch ID продолжают работать: macOS не позволяет приложениям их блокировать.",
        start: "Начать режим очистки",
        overlayTitle: "Режим очистки включен",
        overlayExitFormat: "Чтобы выйти, удерживайте Esc и Return %d с",
        overlayHolding: "Продолжайте удерживать…",
        overlayRemaining: "Завершится само через",
        needsAccessibility: "Для блокировки клавиатуры, трекпада и мыши нужен доступ к Универсальному доступу.",
        secureInput: "Другое приложение защищает поле пароля, поэтому клавиатуру сейчас нельзя заблокировать. Закройте это поле и повторите.",
        failed: "Не удалось заблокировать клавиатуру и мышь. Ничего не изменено."
    )

    static let es = CleaningModeStrings(
        caption: "Bloquea el teclado, el trackpad y el ratón y deja todas las pantallas en negro para limpiar sin activar nada.",
        exitFormat: "Para salir, mantén pulsadas Esc y Retorno durante %1$d segundos. También termina solo tras %2$d minutos, o si el Mac entra en reposo o se bloquea.",
        limits: "El botón de encendido y Touch ID siguen funcionando: macOS no permite que una app los bloquee.",
        start: "Iniciar modo de limpieza",
        overlayTitle: "Modo de limpieza activado",
        overlayExitFormat: "Mantén pulsadas Esc y Retorno durante %d segundos para salir",
        overlayHolding: "Sigue pulsando…",
        overlayRemaining: "Termina solo en",
        needsAccessibility: "Bloquear el teclado, el trackpad y el ratón requiere acceso de Accesibilidad.",
        secureInput: "Otra app está protegiendo un campo de contraseña, así que ahora no se puede bloquear el teclado. Cierra ese campo e inténtalo de nuevo.",
        failed: "No se pudieron bloquear el teclado y el ratón. No se cambió nada."
    )

    static let sk = CleaningModeStrings(
        caption: "Uzamkne klávesnicu, trackpad a myš a stmaví všetky obrazovky, aby ste pri čistení nič nespustili.",
        exitFormat: "Ak chcete skončiť, podržte Esc a Return %1$d sekundy. Režim sa skončí aj sám po %2$d minútach alebo keď Mac zaspí či sa uzamkne.",
        limits: "Tlačidlo napájania a Touch ID fungujú ďalej: macOS nedovolí žiadnej aplikácii ich uzamknúť.",
        start: "Spustiť režim čistenia",
        overlayTitle: "Režim čistenia je zapnutý",
        overlayExitFormat: "Ak chcete skončiť, podržte Esc a Return %d sekundy",
        overlayHolding: "Držte ďalej…",
        overlayRemaining: "Skončí sa samo o",
        needsAccessibility: "Uzamknutie klávesnice, trackpadu a myši vyžaduje prístup k Prístupnosti.",
        secureInput: "Iná aplikácia chráni pole s heslom, preto sa klávesnica teraz nedá uzamknúť. Zatvorte toto pole a skúste to znova.",
        failed: "Klávesnicu a myš sa nepodarilo uzamknúť. Nič sa nezmenilo."
    )

    static let de = CleaningModeStrings(
        caption: "Sperrt Tastatur, Trackpad und Maus und schaltet alle Bildschirme schwarz, damit du putzen kannst, ohne etwas auszulösen.",
        exitFormat: "Zum Beenden Esc und Return %1$d Sekunden gedrückt halten. Der Modus endet auch von selbst nach %2$d Minuten oder wenn der Mac in den Ruhezustand geht oder gesperrt wird.",
        limits: "Ein-/Ausschalter und Touch ID funktionieren weiter: macOS lässt keine App sie sperren.",
        start: "Reinigungsmodus starten",
        overlayTitle: "Reinigungsmodus ist aktiv",
        overlayExitFormat: "Zum Beenden Esc und Return %d Sekunden gedrückt halten",
        overlayHolding: "Weiter gedrückt halten …",
        overlayRemaining: "Endet von selbst in",
        needsAccessibility: "Zum Sperren von Tastatur, Trackpad und Maus ist der Zugriff auf Bedienungshilfen nötig.",
        secureInput: "Eine andere App schützt ein Passwortfeld, daher kann die Tastatur jetzt nicht gesperrt werden. Schließe das Feld und versuche es erneut.",
        failed: "Tastatur und Maus konnten nicht gesperrt werden. Es wurde nichts geändert."
    )

    static let fr = CleaningModeStrings(
        caption: "Verrouille le clavier, le trackpad et la souris et affiche tous les écrans en noir, pour nettoyer sans rien déclencher.",
        exitFormat: "Pour quitter, maintenez Esc et Retour pendant %1$d secondes. Le mode s’arrête aussi seul après %2$d minutes, ou si le Mac se met en veille ou se verrouille.",
        limits: "Le bouton d’alimentation et Touch ID restent actifs : macOS n’autorise aucune app à les verrouiller.",
        start: "Démarrer le mode nettoyage",
        overlayTitle: "Mode nettoyage activé",
        overlayExitFormat: "Maintenez Esc et Retour pendant %d secondes pour quitter",
        overlayHolding: "Continuez à maintenir…",
        overlayRemaining: "S’arrête seul dans",
        needsAccessibility: "Verrouiller le clavier, le trackpad et la souris nécessite l’accès Accessibilité.",
        secureInput: "Une autre app protège un champ de mot de passe, le clavier ne peut donc pas être verrouillé maintenant. Fermez ce champ et réessayez.",
        failed: "Impossible de verrouiller le clavier et la souris. Rien n’a été modifié."
    )

    static let it = CleaningModeStrings(
        caption: "Blocca tastiera, trackpad e mouse e rende neri tutti gli schermi, così puoi pulire senza attivare nulla.",
        exitFormat: "Per uscire, tieni premuti Esc e Invio per %1$d secondi. La modalità termina anche da sola dopo %2$d minuti, o se il Mac va in stop o viene bloccato.",
        limits: "Il tasto di accensione e Touch ID continuano a funzionare: macOS non consente ad alcuna app di bloccarli.",
        start: "Avvia modalità pulizia",
        overlayTitle: "Modalità pulizia attiva",
        overlayExitFormat: "Tieni premuti Esc e Invio per %d secondi per uscire",
        overlayHolding: "Continua a tenere premuto…",
        overlayRemaining: "Termina da sola tra",
        needsAccessibility: "Bloccare tastiera, trackpad e mouse richiede l’accesso ad Accessibilità.",
        secureInput: "Un’altra app protegge un campo password, quindi ora la tastiera non può essere bloccata. Chiudi quel campo e riprova.",
        failed: "Impossibile bloccare tastiera e mouse. Nulla è stato modificato."
    )

    static let ja = CleaningModeStrings(
        caption: "キーボード、トラックパッド、マウスをロックし、すべてのディスプレイを黒くします。誤操作なしで掃除できます。",
        exitFormat: "終了するには、EscとReturnを%1$d秒間押し続けます。%2$d分後、またはMacがスリープやロックした場合も自動で終了します。",
        limits: "電源ボタンとTouch IDは引き続き動作します。macOSはアプリによるロックを許可していません。",
        start: "クリーニングモードを開始",
        overlayTitle: "クリーニングモードはオンです",
        overlayExitFormat: "EscとReturnを%d秒間押し続けると終了します",
        overlayHolding: "そのまま押し続けてください…",
        overlayRemaining: "自動終了まで",
        needsAccessibility: "キーボード、トラックパッド、マウスのロックにはアクセシビリティの許可が必要です。",
        secureInput: "別のアプリがパスワード欄を保護しているため、今はキーボードをロックできません。その欄を閉じてからやり直してください。",
        failed: "キーボードとマウスをロックできませんでした。何も変更されていません。"
    )

    static let ko = CleaningModeStrings(
        caption: "키보드, 트랙패드, 마우스를 잠그고 모든 디스플레이를 검게 하여 아무것도 실행하지 않고 청소할 수 있습니다.",
        exitFormat: "종료하려면 Esc와 Return을 %1$d초 동안 누르고 있으세요. %2$d분이 지나거나 Mac이 잠자기 또는 잠금 상태가 되면 자동으로 종료됩니다.",
        limits: "전원 버튼과 Touch ID는 계속 작동합니다. macOS는 앱이 이를 잠그는 것을 허용하지 않습니다.",
        start: "청소 모드 시작",
        overlayTitle: "청소 모드 켜짐",
        overlayExitFormat: "종료하려면 Esc와 Return을 %d초 동안 누르고 있으세요",
        overlayHolding: "계속 누르고 있으세요…",
        overlayRemaining: "자동 종료까지",
        needsAccessibility: "키보드, 트랙패드, 마우스를 잠그려면 손쉬운 사용 권한이 필요합니다.",
        secureInput: "다른 앱이 암호 입력란을 보호하고 있어 지금은 키보드를 잠글 수 없습니다. 해당 입력란을 닫고 다시 시도하세요.",
        failed: "키보드와 마우스를 잠글 수 없습니다. 변경된 내용은 없습니다."
    )

    static let zhHans = CleaningModeStrings(
        caption: "锁定键盘、触控板和鼠标，并将所有显示器变黑，清洁时不会误触。",
        exitFormat: "要退出，请按住 Esc 和 Return %1$d 秒。%2$d 分钟后，或 Mac 睡眠或锁定时，也会自动结束。",
        limits: "电源按钮和触控 ID 仍可使用：macOS 不允许任何 App 锁定它们。",
        start: "启动清洁模式",
        overlayTitle: "清洁模式已开启",
        overlayExitFormat: "按住 Esc 和 Return %d 秒即可退出",
        overlayHolding: "请继续按住…",
        overlayRemaining: "自动结束倒计时",
        needsAccessibility: "锁定键盘、触控板和鼠标需要辅助功能权限。",
        secureInput: "另一个 App 正在保护密码栏，因此现在无法锁定键盘。请关闭该密码栏后重试。",
        failed: "无法锁定键盘和鼠标。未做任何更改。"
    )

    static let zhTW = CleaningModeStrings(
        caption: "鎖定鍵盤、觸控式軌跡板和滑鼠，並將所有顯示器變黑，清潔時不會誤觸。",
        exitFormat: "若要離開，請按住 Esc 和 Return %1$d 秒。%2$d 分鐘後，或 Mac 睡眠或鎖定時，也會自動結束。",
        limits: "電源按鈕和 Touch ID 仍可使用：macOS 不允許任何 App 鎖定它們。",
        start: "啟動清潔模式",
        overlayTitle: "清潔模式已開啟",
        overlayExitFormat: "按住 Esc 和 Return %d 秒即可離開",
        overlayHolding: "請繼續按住…",
        overlayRemaining: "自動結束倒數",
        needsAccessibility: "鎖定鍵盤、觸控式軌跡板和滑鼠需要輔助使用權限。",
        secureInput: "另一個 App 正在保護密碼欄位，因此目前無法鎖定鍵盤。請關閉該欄位後再試一次。",
        failed: "無法鎖定鍵盤和滑鼠。未做任何變更。"
    )

    static let zhHK = CleaningModeStrings(
        caption: "鎖定鍵盤、觸控式軌跡板和滑鼠，並將所有顯示器變黑，清潔時不會誤觸。",
        exitFormat: "如要離開，請按住 Esc 和 Return %1$d 秒。%2$d 分鐘後，或 Mac 睡眠或鎖定時，亦會自動結束。",
        limits: "電源按鈕和 Touch ID 仍可使用：macOS 不允許任何 App 鎖定它們。",
        start: "啟動清潔模式",
        overlayTitle: "清潔模式已開啟",
        overlayExitFormat: "按住 Esc 和 Return %d 秒即可離開",
        overlayHolding: "請繼續按住…",
        overlayRemaining: "自動結束倒數",
        needsAccessibility: "鎖定鍵盤、觸控式軌跡板和滑鼠需要輔助使用權限。",
        secureInput: "另一個 App 正在保護密碼欄位，因此目前無法鎖定鍵盤。請關閉該欄位後再試一次。",
        failed: "無法鎖定鍵盤和滑鼠。未作任何變更。"
    )

    static let uk = CleaningModeStrings(
        caption: "Блокує клавіатуру, трекпад і мишу та затемнює всі дисплеї, щоб під час чищення нічого не спрацювало.",
        exitFormat: "Щоб вийти, утримуйте Esc і Return %1$d с. Режим також завершиться сам через %2$d хв або якщо Mac засне чи буде заблокований.",
        limits: "Кнопка живлення й Touch ID працюють далі: macOS не дозволяє програмам їх блокувати.",
        start: "Почати режим очищення",
        overlayTitle: "Режим очищення ввімкнено",
        overlayExitFormat: "Щоб вийти, утримуйте Esc і Return %d с",
        overlayHolding: "Утримуйте далі…",
        overlayRemaining: "Завершиться саме через",
        needsAccessibility: "Для блокування клавіатури, трекпада й миші потрібен доступ до Універсального доступу.",
        secureInput: "Інша програма захищає поле пароля, тому клавіатуру зараз не можна заблокувати. Закрийте це поле та спробуйте ще раз.",
        failed: "Не вдалося заблокувати клавіатуру й мишу. Нічого не змінено."
    )
}
