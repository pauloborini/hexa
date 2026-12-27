// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation

/// Strings for the sound block and the system input. Same contract as the
/// other FeatureStrings structs: memberwise init in declaration order, one
/// static per language.
struct SoundStrings {
    let title: String
    let input: String
    let inputTooltip: String
    let noInputs: String
    let inputUnavailable: String
    let inputErrorFormat: String
    let showInPanel: String
    let showInPanelCaption: String
    let favoritesCaption: String
}

extension FeatureStrings {
    static func sound(_ language: AppLanguage) -> SoundStrings {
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

extension SoundStrings {
    static let enUS = SoundStrings(
        title: "Sound",
        input: "Input",
        inputTooltip: "Choose the system input",
        noInputs: "No input found",
        inputUnavailable: "Input unavailable",
        inputErrorFormat: "Could not switch the input: %@",
        showInPanel: "Show sound in the Command Center",
        showInPanelCaption: "Adds volume, output and input. Switching the output never changes the input.",
        favoritesCaption: "Choose which devices appear in the menus. With none chosen, all of them appear."
    )

    static let ptBR = SoundStrings(
        title: "Som",
        input: "Entrada",
        inputTooltip: "Escolher entrada do sistema",
        noInputs: "Nenhuma entrada encontrada",
        inputUnavailable: "Entrada indisponível",
        inputErrorFormat: "Não foi possível trocar a entrada: %@",
        showInPanel: "Mostrar som na central de comando",
        showInPanelCaption: "Adiciona volume, saída e entrada. Trocar a saída nunca muda a entrada.",
        favoritesCaption: "Escolha quais dispositivos aparecem nos menus. Sem nenhum escolhido, aparecem todos."
    )

    static let tr = SoundStrings(
        title: "Ses",
        input: "Giriş",
        inputTooltip: "Sistem girişini seç",
        noInputs: "Giriş bulunamadı",
        inputUnavailable: "Giriş kullanılamıyor",
        inputErrorFormat: "Giriş değiştirilemedi: %@",
        showInPanel: "Sesi komut merkezinde göster",
        showInPanelCaption: "Ses düzeyi, çıkış ve giriş ekler. Çıkışı değiştirmek girişi hiçbir zaman değiştirmez.",
        favoritesCaption: "Menülerde görünecek aygıtları seçin. Hiçbiri seçilmezse tümü görünür."
    )

    static let ru = SoundStrings(
        title: "Звук",
        input: "Вход",
        inputTooltip: "Выбрать системный вход",
        noInputs: "Входы не найдены",
        inputUnavailable: "Вход недоступен",
        inputErrorFormat: "Не удалось сменить вход: %@",
        showInPanel: "Показывать звук в командном центре",
        showInPanelCaption: "Добавляет громкость, выход и вход. Смена выхода никогда не меняет вход.",
        favoritesCaption: "Выберите устройства, которые появятся в меню. Если ничего не выбрано, показываются все."
    )

    static let es = SoundStrings(
        title: "Sonido",
        input: "Entrada",
        inputTooltip: "Elegir la entrada del sistema",
        noInputs: "No se encontró ninguna entrada",
        inputUnavailable: "Entrada no disponible",
        inputErrorFormat: "No se pudo cambiar la entrada: %@",
        showInPanel: "Mostrar sonido en el centro de comando",
        showInPanelCaption: "Añade volumen, salida y entrada. Cambiar la salida nunca cambia la entrada.",
        favoritesCaption: "Elige qué dispositivos aparecen en los menús. Si no eliges ninguno, aparecen todos."
    )

    static let sk = SoundStrings(
        title: "Zvuk",
        input: "Vstup",
        inputTooltip: "Vybrať systémový vstup",
        noInputs: "Nenašiel sa žiadny vstup",
        inputUnavailable: "Vstup nie je dostupný",
        inputErrorFormat: "Vstup sa nepodarilo zmeniť: %@",
        showInPanel: "Zobraziť zvuk v ovládacom centre",
        showInPanelCaption: "Pridá hlasitosť, výstup a vstup. Zmena výstupu nikdy nezmení vstup.",
        favoritesCaption: "Vyberte zariadenia, ktoré sa zobrazia v ponukách. Ak nevyberiete žiadne, zobrazia sa všetky."
    )

    static let de = SoundStrings(
        title: "Ton",
        input: "Eingabe",
        inputTooltip: "Systemeingabe wählen",
        noInputs: "Keine Eingabe gefunden",
        inputUnavailable: "Eingabe nicht verfügbar",
        inputErrorFormat: "Eingabe konnte nicht gewechselt werden: %@",
        showInPanel: "Ton in der Kommandozentrale anzeigen",
        showInPanelCaption: "Fügt Lautstärke, Ausgabe und Eingabe hinzu. Ein Wechsel der Ausgabe ändert nie die Eingabe.",
        favoritesCaption: "Wähle, welche Geräte in den Menüs erscheinen. Ohne Auswahl erscheinen alle."
    )

    static let fr = SoundStrings(
        title: "Son",
        input: "Entrée",
        inputTooltip: "Choisir l’entrée du système",
        noInputs: "Aucune entrée trouvée",
        inputUnavailable: "Entrée indisponible",
        inputErrorFormat: "Impossible de changer l’entrée : %@",
        showInPanel: "Afficher le son dans le centre de commande",
        showInPanelCaption: "Ajoute le volume, la sortie et l’entrée. Changer la sortie ne change jamais l’entrée.",
        favoritesCaption: "Choisissez les appareils affichés dans les menus. Sans choix, ils y figurent tous."
    )

    static let it = SoundStrings(
        title: "Suono",
        input: "Ingresso",
        inputTooltip: "Scegli l’ingresso di sistema",
        noInputs: "Nessun ingresso trovato",
        inputUnavailable: "Ingresso non disponibile",
        inputErrorFormat: "Impossibile cambiare l’ingresso: %@",
        showInPanel: "Mostra il suono nel centro di comando",
        showInPanelCaption: "Aggiunge volume, uscita e ingresso. Cambiare l’uscita non cambia mai l’ingresso.",
        favoritesCaption: "Scegli quali dispositivi compaiono nei menu. Se non ne scegli nessuno, compaiono tutti."
    )

    static let ja = SoundStrings(
        title: "サウンド",
        input: "入力",
        inputTooltip: "システムの入力を選択",
        noInputs: "入力が見つかりません",
        inputUnavailable: "入力を利用できません",
        inputErrorFormat: "入力を切り替えられませんでした: %@",
        showInPanel: "コマンドセンターにサウンドを表示",
        showInPanelCaption: "音量、出力、入力を追加します。出力を切り替えても入力は変わりません。",
        favoritesCaption: "メニューに表示するデバイスを選びます。何も選ばない場合は、すべて表示します。"
    )

    static let ko = SoundStrings(
        title: "사운드",
        input: "입력",
        inputTooltip: "시스템 입력 선택",
        noInputs: "입력을 찾을 수 없음",
        inputUnavailable: "입력을 사용할 수 없음",
        inputErrorFormat: "입력을 전환할 수 없음: %@",
        showInPanel: "명령 센터에 사운드 표시",
        showInPanelCaption: "음량, 출력, 입력을 추가합니다. 출력을 바꿔도 입력은 바뀌지 않습니다.",
        favoritesCaption: "메뉴에 표시할 기기를 선택하세요. 선택하지 않으면 모두 표시됩니다."
    )

    static let zhHans = SoundStrings(
        title: "声音",
        input: "输入",
        inputTooltip: "选择系统输入",
        noInputs: "未找到输入设备",
        inputUnavailable: "输入不可用",
        inputErrorFormat: "无法切换输入：%@",
        showInPanel: "在命令中心中显示声音",
        showInPanelCaption: "添加音量、输出和输入。切换输出不会更改输入。",
        favoritesCaption: "选择要在菜单中显示的设备。如果未选择，则显示所有设备。"
    )

    static let zhTW = SoundStrings(
        title: "聲音",
        input: "輸入",
        inputTooltip: "選擇系統輸入",
        noInputs: "找不到輸入裝置",
        inputUnavailable: "輸入無法使用",
        inputErrorFormat: "無法切換輸入：%@",
        showInPanel: "在命令中心中顯示聲音",
        showInPanelCaption: "加入音量、輸出和輸入。切換輸出不會更改輸入。",
        favoritesCaption: "選擇要在選單中顯示的裝置。若未選擇，則顯示所有裝置。"
    )

    static let zhHK = SoundStrings(
        title: "聲音",
        input: "輸入",
        inputTooltip: "選擇系統輸入",
        noInputs: "找不到輸入裝置",
        inputUnavailable: "輸入無法使用",
        inputErrorFormat: "無法切換輸入：%@",
        showInPanel: "在命令中心中顯示聲音",
        showInPanelCaption: "加入音量、輸出和輸入。切換輸出不會更改輸入。",
        favoritesCaption: "選擇要在選單中顯示的裝置。如未選擇，則顯示所有裝置。"
    )

    static let uk = SoundStrings(
        title: "Звук",
        input: "Вхід",
        inputTooltip: "Вибрати системний вхід",
        noInputs: "Входів не знайдено",
        inputUnavailable: "Вхід недоступний",
        inputErrorFormat: "Не вдалося змінити вхід: %@",
        showInPanel: "Показувати звук у командному центрі",
        showInPanelCaption: "Додає гучність, вихід і вхід. Зміна виходу ніколи не змінює вхід.",
        favoritesCaption: "Виберіть пристрої, які з’являться в меню. Якщо нічого не вибрано, показуються всі."
    )
}
