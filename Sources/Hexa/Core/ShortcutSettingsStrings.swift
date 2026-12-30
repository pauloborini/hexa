// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import Foundation

struct ShortcutSettingsStrings {
    let active: String
    let inactive: String
}

extension FeatureStrings {
    static func shortcuts(_ language: AppLanguage) -> ShortcutSettingsStrings {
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

extension ShortcutSettingsStrings {
    static func groupEnergyAmbient(_ language: AppLanguage) -> String {
        switch language {
        case .enUS: return "Power and display"
        case .ptBR: return "Energia e tela"
        case .tr: return "Güç ve ekran"
        case .ru: return "Питание и дисплей"
        case .es: return "Energía y pantalla"
        case .sk: return "Energia a displej"
        case .de: return "Energie und Display"
        case .fr: return "Énergie et écran"
        case .it: return "Energia e schermo"
        case .ja: return "エネルギーとディスプレイ"
        case .ko: return "에너지 및 디스플레이"
        case .zhHans: return "能耗与显示器"
        case .zhTW, .zhHK: return "能耗與顯示器"
        case .uk: return "Живлення та дисплей"
        }
    }
}

extension ShortcutSettingsStrings {
    static let enUS = ShortcutSettingsStrings(
        active: "Active",
        inactive: "Inactive"
    )

    static let ptBR = ShortcutSettingsStrings(
        active: "Ativo",
        inactive: "Inativo"
    )

    static let tr = ShortcutSettingsStrings(
        active: "Etkin",
        inactive: "Etkin değil"
    )

    static let ru = ShortcutSettingsStrings(
        active: "Активно",
        inactive: "Неактивно"
    )

    static let es = ShortcutSettingsStrings(
        active: "Activo",
        inactive: "Inactivo"
    )

    static let sk = ShortcutSettingsStrings(
        active: "Aktívna",
        inactive: "Neaktívna"
    )

    static let de = ShortcutSettingsStrings(
        active: "Aktiv",
        inactive: "Inaktiv"
    )

    static let fr = ShortcutSettingsStrings(
        active: "Actif",
        inactive: "Inactif"
    )

    static let it = ShortcutSettingsStrings(
        active: "Attiva",
        inactive: "Inattiva"
    )

    static let ja = ShortcutSettingsStrings(
        active: "有効",
        inactive: "無効"
    )

    static let ko = ShortcutSettingsStrings(
        active: "활성",
        inactive: "비활성"
    )

    static let zhHans = ShortcutSettingsStrings(
        active: "已启用",
        inactive: "未启用"
    )

    static let zhTW = ShortcutSettingsStrings(
        active: "已啟用",
        inactive: "未啟用"
    )

    static let zhHK = ShortcutSettingsStrings(
        active: "已啟用",
        inactive: "未啟用"
    )
    static let uk = ShortcutSettingsStrings(
        active: "Активно",
        inactive: "Неактивно"
    )
}
