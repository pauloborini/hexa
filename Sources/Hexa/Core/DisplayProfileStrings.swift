// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation

/// Strings for display profiles. Same contract as the other FeatureStrings
/// structs: memberwise init in declaration order, one static per language.
struct DisplayProfileStrings {
    let title: String
    let caption: String
    let save: String
    let nameFormat: String
    let nameLabel: String
    let apply: String
    let delete: String
    let limitFormat: String
    let showInPanel: String
    let showInPanelCaption: String
    let shortcuts: String
    let edit: String
    let useCurrent: String
    let cancel: String
    let confirm: String
    let inUse: String
    let applying: String
    let deleteFormat: String
}

extension FeatureStrings {
    static func displayProfiles(_ language: AppLanguage) -> DisplayProfileStrings {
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

extension DisplayProfileStrings {
    static let enUS = DisplayProfileStrings(
        title: "Display profiles",
        caption: "Adjust your displays, save the result and come back to it in one click. Displays that are not connected are skipped.",
        save: "Save as profile",
        nameFormat: "Profile %d",
        nameLabel: "Profile name",
        apply: "Apply profile",
        delete: "Delete profile",
        limitFormat: "You can keep up to %d profiles.",
        showInPanel: "Show profiles in the Command Center",
        showInPanelCaption: "Adds a row of profile buttons below the brightness slider.",
        shortcuts: "Use shortcuts for profiles",
        edit: "Edit profile",
        useCurrent: "Also replace the saved levels with what the displays show now",
        cancel: "Cancel",
        confirm: "Save",
        inUse: "In use",
        applying: "Applying profile…",
        deleteFormat: "Delete “%@”?"
    )

    static let ptBR = DisplayProfileStrings(
        title: "Perfis de tela",
        caption: "Ajuste as telas, salve o resultado e volte a ele em um clique. Telas desconectadas são ignoradas.",
        save: "Salvar como perfil",
        nameFormat: "Perfil %d",
        nameLabel: "Nome do perfil",
        apply: "Aplicar perfil",
        delete: "Excluir perfil",
        limitFormat: "É possível guardar até %d perfis.",
        showInPanel: "Mostrar perfis na central de comando",
        showInPanelCaption: "Adiciona uma linha com os perfis abaixo do controle de brilho.",
        shortcuts: "Usar atalhos para os perfis",
        edit: "Editar perfil",
        useCurrent: "Trocar também os níveis salvos pelo que as telas mostram agora",
        cancel: "Cancelar",
        confirm: "Salvar",
        inUse: "Em uso",
        applying: "Aplicando perfil…",
        deleteFormat: "Excluir “%@”?"
    )

    static let tr = DisplayProfileStrings(
        title: "Ekran profilleri",
        caption: "Ekranlarınızı ayarlayın, sonucu kaydedin ve tek tıkla geri dönün. Bağlı olmayan ekranlar atlanır.",
        save: "Profil olarak kaydet",
        nameFormat: "Profil %d",
        nameLabel: "Profil adı",
        apply: "Profili uygula",
        delete: "Profili sil",
        limitFormat: "En fazla %d profil saklayabilirsiniz.",
        showInPanel: "Profilleri komut merkezinde göster",
        showInPanelCaption: "Parlaklık sürgüsünün altına profil düğmeleri ekler.",
        shortcuts: "Profiller için kestirme kullan",
        edit: "Profili düzenle",
        useCurrent: "Kayıtlı düzeyleri de ekranların şu anki düzeyleriyle değiştir",
        cancel: "Vazgeç",
        confirm: "Kaydet",
        inUse: "Kullanımda",
        applying: "Profil uygulanıyor…",
        deleteFormat: "“%@” silinsin mi?"
    )

    static let ru = DisplayProfileStrings(
        title: "Профили дисплеев",
        caption: "Настройте дисплеи, сохраните результат и возвращайтесь к нему одним щелчком. Неподключенные дисплеи пропускаются.",
        save: "Сохранить как профиль",
        nameFormat: "Профиль %d",
        nameLabel: "Имя профиля",
        apply: "Применить профиль",
        delete: "Удалить профиль",
        limitFormat: "Можно хранить до %d профилей.",
        showInPanel: "Показывать профили в командном центре",
        showInPanelCaption: "Добавляет ряд кнопок профилей под регулятором яркости.",
        shortcuts: "Сочетания клавиш для профилей",
        edit: "Изменить профиль",
        useCurrent: "Также заменить сохраненные уровни текущими уровнями дисплеев",
        cancel: "Отменить",
        confirm: "Сохранить",
        inUse: "Используется",
        applying: "Применение профиля…",
        deleteFormat: "Удалить «%@»?"
    )

    static let es = DisplayProfileStrings(
        title: "Perfiles de pantalla",
        caption: "Ajusta las pantallas, guarda el resultado y vuelve a él con un clic. Las pantallas desconectadas se omiten.",
        save: "Guardar como perfil",
        nameFormat: "Perfil %d",
        nameLabel: "Nombre del perfil",
        apply: "Aplicar perfil",
        delete: "Eliminar perfil",
        limitFormat: "Puedes guardar hasta %d perfiles.",
        showInPanel: "Mostrar perfiles en el centro de comando",
        showInPanelCaption: "Añade una fila de perfiles debajo del control de brillo.",
        shortcuts: "Usar atajos para los perfiles",
        edit: "Editar perfil",
        useCurrent: "Reemplazar también los niveles guardados por los que muestran ahora las pantallas",
        cancel: "Cancelar",
        confirm: "Guardar",
        inUse: "En uso",
        applying: "Aplicando perfil…",
        deleteFormat: "¿Eliminar “%@”?"
    )

    static let sk = DisplayProfileStrings(
        title: "Profily obrazoviek",
        caption: "Nastavte obrazovky, uložte výsledok a vráťte sa k nemu jedným kliknutím. Nepripojené obrazovky sa vynechajú.",
        save: "Uložiť ako profil",
        nameFormat: "Profil %d",
        nameLabel: "Názov profilu",
        apply: "Použiť profil",
        delete: "Vymazať profil",
        limitFormat: "Môžete uložiť najviac %d profily.",
        showInPanel: "Zobraziť profily v ovládacom centre",
        showInPanelCaption: "Pridá riadok s profilmi pod posuvník jasu.",
        shortcuts: "Používať skratky pre profily",
        edit: "Upraviť profil",
        useCurrent: "Nahradiť aj uložené úrovne tým, čo obrazovky práve zobrazujú",
        cancel: "Zrušiť",
        confirm: "Uložiť",
        inUse: "Používa sa",
        applying: "Používa sa profil…",
        deleteFormat: "Vymazať „%@“?"
    )

    static let de = DisplayProfileStrings(
        title: "Bildschirmprofile",
        caption: "Stelle deine Bildschirme ein, sichere das Ergebnis und kehre mit einem Klick dorthin zurück. Nicht verbundene Bildschirme werden übersprungen.",
        save: "Als Profil sichern",
        nameFormat: "Profil %d",
        nameLabel: "Profilname",
        apply: "Profil anwenden",
        delete: "Profil löschen",
        limitFormat: "Du kannst bis zu %d Profile sichern.",
        showInPanel: "Profile in der Kommandozentrale anzeigen",
        showInPanelCaption: "Fügt unter dem Helligkeitsregler eine Zeile mit Profilen hinzu.",
        shortcuts: "Kurzbefehle für Profile verwenden",
        edit: "Profil bearbeiten",
        useCurrent: "Auch die gesicherten Werte durch die aktuellen der Bildschirme ersetzen",
        cancel: "Abbrechen",
        confirm: "Sichern",
        inUse: "In Gebrauch",
        applying: "Profil wird angewendet …",
        deleteFormat: "„%@“ löschen?"
    )

    static let fr = DisplayProfileStrings(
        title: "Profils d’écran",
        caption: "Réglez vos écrans, enregistrez le résultat et retrouvez-le en un clic. Les écrans non connectés sont ignorés.",
        save: "Enregistrer comme profil",
        nameFormat: "Profil %d",
        nameLabel: "Nom du profil",
        apply: "Appliquer le profil",
        delete: "Supprimer le profil",
        limitFormat: "Vous pouvez conserver jusqu’à %d profils.",
        showInPanel: "Afficher les profils dans le centre de commande",
        showInPanelCaption: "Ajoute une rangée de profils sous le curseur de luminosité.",
        shortcuts: "Utiliser des raccourcis pour les profils",
        edit: "Modifier le profil",
        useCurrent: "Remplacer aussi les niveaux enregistrés par ceux des écrans en ce moment",
        cancel: "Annuler",
        confirm: "Enregistrer",
        inUse: "Utilisé",
        applying: "Application du profil…",
        deleteFormat: "Supprimer « %@ » ?"
    )

    static let it = DisplayProfileStrings(
        title: "Profili schermo",
        caption: "Regola gli schermi, salva il risultato e ritrovalo con un clic. Gli schermi non collegati vengono ignorati.",
        save: "Salva come profilo",
        nameFormat: "Profilo %d",
        nameLabel: "Nome del profilo",
        apply: "Applica profilo",
        delete: "Elimina profilo",
        limitFormat: "Puoi conservare fino a %d profili.",
        showInPanel: "Mostra i profili nel centro di comando",
        showInPanelCaption: "Aggiunge una riga di profili sotto il cursore della luminosità.",
        shortcuts: "Usa scorciatoie per i profili",
        edit: "Modifica profilo",
        useCurrent: "Sostituisci anche i livelli salvati con quelli attuali degli schermi",
        cancel: "Annulla",
        confirm: "Salva",
        inUse: "In uso",
        applying: "Applicazione del profilo…",
        deleteFormat: "Eliminare “%@”?"
    )

    static let ja = DisplayProfileStrings(
        title: "ディスプレイプロファイル",
        caption: "ディスプレイを調整して保存すると、クリック1回でその状態に戻せます。接続されていないディスプレイはスキップされます。",
        save: "プロファイルとして保存",
        nameFormat: "プロファイル %d",
        nameLabel: "プロファイル名",
        apply: "プロファイルを適用",
        delete: "プロファイルを削除",
        limitFormat: "プロファイルは%d個まで保存できます。",
        showInPanel: "コマンドセンターにプロファイルを表示",
        showInPanelCaption: "明るさスライダーの下にプロファイルのボタンを追加します。",
        shortcuts: "プロファイルのショートカットを使う",
        edit: "プロファイルを編集",
        useCurrent: "保存したレベルも現在のディスプレイのレベルに置き換える",
        cancel: "キャンセル",
        confirm: "保存",
        inUse: "使用中",
        applying: "プロファイルを適用中…",
        deleteFormat: "“%@”を削除しますか？"
    )

    static let ko = DisplayProfileStrings(
        title: "디스플레이 프로필",
        caption: "디스플레이를 조절하고 저장하면 클릭 한 번으로 되돌아갈 수 있습니다. 연결되지 않은 디스플레이는 건너뜁니다.",
        save: "프로필로 저장",
        nameFormat: "프로필 %d",
        nameLabel: "프로필 이름",
        apply: "프로필 적용",
        delete: "프로필 삭제",
        limitFormat: "프로필은 최대 %d개까지 저장할 수 있습니다.",
        showInPanel: "명령 센터에 프로필 표시",
        showInPanelCaption: "밝기 슬라이더 아래에 프로필 버튼을 추가합니다.",
        shortcuts: "프로필 단축키 사용",
        edit: "프로필 편집",
        useCurrent: "저장된 밝기도 현재 디스플레이 밝기로 바꾸기",
        cancel: "취소",
        confirm: "저장",
        inUse: "사용 중",
        applying: "프로필 적용 중…",
        deleteFormat: "“%@”을(를) 삭제할까요?"
    )

    static let zhHans = DisplayProfileStrings(
        title: "显示器配置",
        caption: "调整显示器并保存，之后点按一次即可恢复。未连接的显示器会被跳过。",
        save: "存储为配置",
        nameFormat: "配置 %d",
        nameLabel: "配置名称",
        apply: "应用配置",
        delete: "删除配置",
        limitFormat: "最多可保存 %d 个配置。",
        showInPanel: "在命令中心中显示配置",
        showInPanelCaption: "在亮度滑块下方添加一行配置按钮。",
        shortcuts: "使用配置快捷键",
        edit: "编辑配置",
        useCurrent: "同时将已存储的亮度替换为显示器当前的亮度",
        cancel: "取消",
        confirm: "存储",
        inUse: "使用中",
        applying: "正在应用配置…",
        deleteFormat: "删除“%@”？"
    )

    static let zhTW = DisplayProfileStrings(
        title: "顯示器設定檔",
        caption: "調整顯示器並儲存，之後按一下即可恢復。未連接的顯示器會略過。",
        save: "儲存為設定檔",
        nameFormat: "設定檔 %d",
        nameLabel: "設定檔名稱",
        apply: "套用設定檔",
        delete: "刪除設定檔",
        limitFormat: "最多可儲存 %d 個設定檔。",
        showInPanel: "在命令中心中顯示設定檔",
        showInPanelCaption: "在亮度滑桿下方加入一列設定檔按鈕。",
        shortcuts: "使用設定檔快速鍵",
        edit: "編輯設定檔",
        useCurrent: "同時以顯示器目前的亮度取代已儲存的亮度",
        cancel: "取消",
        confirm: "儲存",
        inUse: "使用中",
        applying: "正在套用設定檔…",
        deleteFormat: "要刪除「%@」嗎？"
    )

    static let zhHK = DisplayProfileStrings(
        title: "顯示器設定檔",
        caption: "調整顯示器並儲存，之後按一下即可回復。未連接的顯示器會略過。",
        save: "儲存為設定檔",
        nameFormat: "設定檔 %d",
        nameLabel: "設定檔名稱",
        apply: "套用設定檔",
        delete: "刪除設定檔",
        limitFormat: "最多可儲存 %d 個設定檔。",
        showInPanel: "在命令中心中顯示設定檔",
        showInPanelCaption: "在亮度滑桿下方加入一列設定檔按鈕。",
        shortcuts: "使用設定檔快捷鍵",
        edit: "編輯設定檔",
        useCurrent: "同時以顯示器目前的亮度取代已儲存的亮度",
        cancel: "取消",
        confirm: "儲存",
        inUse: "使用中",
        applying: "正在套用設定檔…",
        deleteFormat: "要刪除「%@」嗎？"
    )

    static let uk = DisplayProfileStrings(
        title: "Профілі дисплеїв",
        caption: "Налаштуйте дисплеї, збережіть результат і повертайтеся до нього одним клацанням. Непід’єднані дисплеї пропускаються.",
        save: "Зберегти як профіль",
        nameFormat: "Профіль %d",
        nameLabel: "Назва профілю",
        apply: "Застосувати профіль",
        delete: "Видалити профіль",
        limitFormat: "Можна зберегти до %d профілів.",
        showInPanel: "Показувати профілі в командному центрі",
        showInPanelCaption: "Додає рядок профілів під повзунком яскравості.",
        shortcuts: "Використовувати скорочення для профілів",
        edit: "Змінити профіль",
        useCurrent: "Також замінити збережені рівні поточними рівнями дисплеїв",
        cancel: "Скасувати",
        confirm: "Зберегти",
        inUse: "Використовується",
        applying: "Застосування профілю…",
        deleteFormat: "Видалити «%@»?"
    )
}
