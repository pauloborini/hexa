// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation

/// Localized association evidence and recent history strings for the Uninstaller.
struct UninstallerEvidenceFeatureStrings {
    let reviewFailed: String
    let onlyLeftovers: String
    let reviewCask: String
    let quitBeforeBrew: String
    let foldersUnreadable: String
    let spotlightPartial: String
    let sizePartial: String
    let serviceNotUnloaded: String
    let leftoversRemain: String
    let selectedAppEvidence: String
    let signedGroupFormat: String
    let containerMetadataFormat: String
    let bundleIdentifierFormat: String
    let relatedNameFormat: String
    let relatedNameGeneric: String
    let recentHistoryTitle: String
    let clearHistoryButton: String
    let historySummaryFormat: String
    let historyRemovedCountFormat: String
    let historyFailedCountFormat: String

    func scanWarning(_ issues: Set<AppUninstaller.ScanIssue>) -> String? {
        guard !issues.isEmpty else { return nil }
        return AppUninstaller.ScanIssue.allCases.filter(issues.contains).map { issue in
            switch issue {
            case .reading: return foldersUnreadable
            case .spotlight: return spotlightPartial
            case .sizing: return sizePartial
            }
        }.joined(separator: " ")
    }

    /// Formats a compact single-line summary for one persisted uninstaller history entry.
    func historySummary(
        removedCount: Int?,
        movedBytes: Int64?,
        freedBytes: Int64?,
        failedCount: Int?
    ) -> String {
        let removed = max(0, removedCount ?? 0)
        let totalBytes = max(0, max(0, movedBytes ?? 0) + max(0, freedBytes ?? 0))
        var parts: [String] = []
        if totalBytes > 0 {
            let sizeText = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            parts.append(String(format: historySummaryFormat, removed, sizeText))
        } else {
            parts.append(String(format: historyRemovedCountFormat, removed))
        }
        if let failedCount, failedCount > 0 {
            parts.append(String(format: historyFailedCountFormat, failedCount))
        }
        return parts.joined(separator: " · ")
    }
}

extension FeatureStrings {
    static func uninstallerEvidence(_ language: AppLanguage) -> UninstallerEvidenceFeatureStrings {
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
        case .uk: return .uk
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        }
    }
}

extension UninstallerEvidenceFeatureStrings {
    static let enUS = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Review failed items",
        onlyLeftovers: "Leftovers only",
        reviewCask: "Review all apps in this cask together.",
        quitBeforeBrew: "Hexa will first ask these apps to quit: %@.",
        foldersUnreadable: "Some folders could not be read.",
        spotlightPartial: "Spotlight results may be incomplete.",
        sizePartial: "Some sizes are incomplete.",
        serviceNotUnloaded: "The service could not be unloaded.",
        leftoversRemain: "The app stays until its selected leftovers are removed.",
        selectedAppEvidence: "Selected app bundle",
        signedGroupFormat: "Signed group: %@",
        containerMetadataFormat: "Container metadata: %@",
        bundleIdentifierFormat: "Bundle ID: %@",
        relatedNameFormat: "Related match (%@)",
        relatedNameGeneric: "Related name match",
        recentHistoryTitle: "Recent removals",
        clearHistoryButton: "Clear history",
        historySummaryFormat: "Removed: %1$d (%2$@)",
        historyRemovedCountFormat: "Removed: %d",
        historyFailedCountFormat: "Failed: %d"
    )

    static let ptBR = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Revisar falhas",
        onlyLeftovers: "Só resíduos",
        reviewCask: "Revise juntos todos os apps deste pacote.",
        quitBeforeBrew: "Antes de continuar, o Hexa vai pedir que estes apps fechem: %@.",
        foldersUnreadable: "Algumas pastas não puderam ser lidas.",
        spotlightPartial: "O Spotlight pode ter omitido resultados.",
        sizePartial: "Alguns tamanhos estão incompletos.",
        serviceNotUnloaded: "Não foi possível descarregar o serviço.",
        leftoversRemain: "O app permanece até que as sobras selecionadas sejam removidas.",
        selectedAppEvidence: "Pacote do app selecionado",
        signedGroupFormat: "Grupo assinado: %@",
        containerMetadataFormat: "Metadados do container: %@",
        bundleIdentifierFormat: "Bundle ID: %@",
        relatedNameFormat: "Correspondência relacionada (%@)",
        relatedNameGeneric: "Correspondência por nome",
        recentHistoryTitle: "Remoções recentes",
        clearHistoryButton: "Limpar histórico",
        historySummaryFormat: "Removidos: %1$d (%2$@)",
        historyRemovedCountFormat: "Removidos: %d",
        historyFailedCountFormat: "Falhas: %d"
    )

    static let es = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Revisar fallos",
        onlyLeftovers: "Solo restos",
        reviewCask: "Revisa juntas todas las apps de este paquete.",
        quitBeforeBrew: "Hexa pedirá primero que se cierren estas apps: %@.",
        foldersUnreadable: "No se pudieron leer algunas carpetas.",
        spotlightPartial: "Resultados de Spotlight incompletos.",
        sizePartial: "Algunos tamaños están incompletos.",
        serviceNotUnloaded: "No se pudo descargar el servicio.",
        leftoversRemain: "La app permanece hasta que se eliminen los restos seleccionados.",
        selectedAppEvidence: "Paquete de la app seleccionada",
        signedGroupFormat: "Grupo firmado: %@",
        containerMetadataFormat: "Metadatos del contenedor: %@",
        bundleIdentifierFormat: "Bundle ID: %@",
        relatedNameFormat: "Coincidencia relacionada (%@)",
        relatedNameGeneric: "Coincidencia por nombre",
        recentHistoryTitle: "Eliminaciones recientes",
        clearHistoryButton: "Limpiar historial",
        historySummaryFormat: "Eliminados: %1$d (%2$@)",
        historyRemovedCountFormat: "Eliminados: %d",
        historyFailedCountFormat: "Errores: %d"
    )

    static let fr = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Revoir les échecs",
        onlyLeftovers: "Résidus seuls",
        reviewCask: "Vérifiez ensemble toutes les apps de ce paquet.",
        quitBeforeBrew: "Hexa demandera d’abord la fermeture de ces apps : %@.",
        foldersUnreadable: "Certains dossiers sont illisibles.",
        spotlightPartial: "Résultats Spotlight potentiellement incomplets.",
        sizePartial: "Certaines tailles sont incomplètes.",
        serviceNotUnloaded: "Impossible de décharger le service.",
        leftoversRemain: "L’app reste en place jusqu’à la suppression des éléments résiduels sélectionnés.",
        selectedAppEvidence: "Paquet de l'app sélectionnée",
        signedGroupFormat: "Groupe signé : %@",
        containerMetadataFormat: "Métadonnées du conteneur : %@",
        bundleIdentifierFormat: "Identifiant du paquet : %@",
        relatedNameFormat: "Correspondance associée (%@)",
        relatedNameGeneric: "Correspondance par nom",
        recentHistoryTitle: "Suppressions récentes",
        clearHistoryButton: "Effacer l'historique",
        historySummaryFormat: "Supprimés : %1$d (%2$@)",
        historyRemovedCountFormat: "Supprimés : %d",
        historyFailedCountFormat: "Échecs : %d"
    )

    static let de = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Fehler prüfen",
        onlyLeftovers: "Nur Reste",
        reviewCask: "Alle Apps dieses Pakets zusammen prüfen.",
        quitBeforeBrew: "Hexa fordert zuerst diese Apps zum Beenden auf: %@.",
        foldersUnreadable: "Einige Ordner sind nicht lesbar.",
        spotlightPartial: "Spotlight-Ergebnisse eventuell unvollständig.",
        sizePartial: "Einige Größenangaben sind unvollständig.",
        serviceNotUnloaded: "Der Dienst konnte nicht entladen werden.",
        leftoversRemain: "Die App bleibt erhalten, bis die ausgewählten Überreste entfernt wurden.",
        selectedAppEvidence: "Ausgewähltes App-Paket",
        signedGroupFormat: "Signierte Gruppe: %@",
        containerMetadataFormat: "Container-Metadaten: %@",
        bundleIdentifierFormat: "Bundle-ID: %@",
        relatedNameFormat: "Zugehöriger Treffer (%@)",
        relatedNameGeneric: "Namensübereinstimmung",
        recentHistoryTitle: "Letzte Entfernungen",
        clearHistoryButton: "Verlauf löschen",
        historySummaryFormat: "Entfernt: %1$d (%2$@)",
        historyRemovedCountFormat: "Entfernt: %d",
        historyFailedCountFormat: "Fehlgeschlagen: %d"
    )

    static let it = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Rivedi errori",
        onlyLeftovers: "Solo residui",
        reviewCask: "Controlla insieme tutte le app di questo pacchetto.",
        quitBeforeBrew: "Prima Hexa chiederà di chiudere queste app: %@.",
        foldersUnreadable: "Alcune cartelle non sono leggibili.",
        spotlightPartial: "Possibili risultati incompleti di Spotlight.",
        sizePartial: "Alcune dimensioni sono incomplete.",
        serviceNotUnloaded: "Impossibile disattivare il servizio.",
        leftoversRemain: "L’app rimane finché non vengono rimossi i residui selezionati.",
        selectedAppEvidence: "Pacchetto dell'app selezionata",
        signedGroupFormat: "Gruppo firmato: %@",
        containerMetadataFormat: "Metadati del contenitore: %@",
        bundleIdentifierFormat: "Bundle ID: %@",
        relatedNameFormat: "Corrispondenza correlata (%@)",
        relatedNameGeneric: "Corrispondenza per nome",
        recentHistoryTitle: "Rimozioni recenti",
        clearHistoryButton: "Cancella cronologia",
        historySummaryFormat: "Rimossi: %1$d (%2$@)",
        historyRemovedCountFormat: "Rimossi: %d",
        historyFailedCountFormat: "Non riusciti: %d"
    )

    static let tr = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Hataları incele",
        onlyLeftovers: "Yalnızca kalıntılar",
        reviewCask: "Bu paketin tüm uygulamalarını birlikte inceleyin.",
        quitBeforeBrew: "Hexa önce şu uygulamaların kapanmasını isteyecek: %@.",
        foldersUnreadable: "Bazı klasörler okunamadı.",
        spotlightPartial: "Spotlight sonuçları eksik olabilir.",
        sizePartial: "Bazı boyutlar eksik.",
        serviceNotUnloaded: "Servis durdurulamadı.",
        leftoversRemain: "Seçilen kalıntılar kaldırılana kadar uygulama yerinde kalır.",
        selectedAppEvidence: "Seçilen uygulama paketi",
        signedGroupFormat: "İmzalı grup: %@",
        containerMetadataFormat: "Kapsayıcı meta verisi: %@",
        bundleIdentifierFormat: "Paket kimliği: %@",
        relatedNameFormat: "İlgili eşleşme (%@)",
        relatedNameGeneric: "Ada göre eşleşme",
        recentHistoryTitle: "Son kaldırmalar",
        clearHistoryButton: "Geçmişi temizle",
        historySummaryFormat: "Kaldırılan: %1$d (%2$@)",
        historyRemovedCountFormat: "Kaldırılan: %d",
        historyFailedCountFormat: "Başarısız: %d"
    )

    static let ru = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Проверить ошибки",
        onlyLeftovers: "Только остатки",
        reviewCask: "Проверьте все приложения пакета вместе.",
        quitBeforeBrew: "Сначала Hexa запросит закрытие приложений: %@.",
        foldersUnreadable: "Некоторые папки недоступны.",
        spotlightPartial: "Результаты Spotlight могут быть неполными.",
        sizePartial: "Некоторые размеры неполные.",
        serviceNotUnloaded: "Не удалось выгрузить службу.",
        leftoversRemain: "Приложение останется, пока не будут удалены выбранные остатки.",
        selectedAppEvidence: "Пакет выбранного приложения",
        signedGroupFormat: "Подписанная группа: %@",
        containerMetadataFormat: "Метаданные контейнера: %@",
        bundleIdentifierFormat: "Bundle ID: %@",
        relatedNameFormat: "Связанное совпадение (%@)",
        relatedNameGeneric: "Совпадение по имени",
        recentHistoryTitle: "Недавние удаления",
        clearHistoryButton: "Очистить историю",
        historySummaryFormat: "Удалено: %1$d (%2$@)",
        historyRemovedCountFormat: "Удалено: %d",
        historyFailedCountFormat: "Ошибок: %d"
    )

    static let sk = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Skontrolovať chyby",
        onlyLeftovers: "Iba zvyšky",
        reviewCask: "Skontrolujte všetky aplikácie balíka spolu.",
        quitBeforeBrew: "Hexa najprv požiada o zatvorenie aplikácií: %@.",
        foldersUnreadable: "Niektoré priečinky sa nedajú prečítať.",
        spotlightPartial: "Výsledky Spotlight môžu byť neúplné.",
        sizePartial: "Niektoré veľkosti sú neúplné.",
        serviceNotUnloaded: "Službu sa nepodarilo vypnúť.",
        leftoversRemain: "Aplikácia zostane, kým sa neodstránia vybrané zvyšky.",
        selectedAppEvidence: "Vybraný balík aplikácie",
        signedGroupFormat: "Podpísaná skupina: %@",
        containerMetadataFormat: "Metadáta kontajnera: %@",
        bundleIdentifierFormat: "Bundle ID: %@",
        relatedNameFormat: "Súvisiaca zhoda (%@)",
        relatedNameGeneric: "Zhoda podľa názvu",
        recentHistoryTitle: "Nedávne odstránenia",
        clearHistoryButton: "Vymazať históriu",
        historySummaryFormat: "Odstránené: %1$d (%2$@)",
        historyRemovedCountFormat: "Odstránené: %d",
        historyFailedCountFormat: "Zlyhané: %d"
    )

    static let ja = UninstallerEvidenceFeatureStrings(
        reviewFailed: "失敗した項目を確認",
        onlyLeftovers: "残存ファイルのみ",
        reviewCask: "このパッケージの全アプリをまとめて確認してください。",
        quitBeforeBrew: "最初に次のアプリに終了を要求します：%@。",
        foldersUnreadable: "一部のフォルダを読み取れません。",
        spotlightPartial: "Spotlight の結果が不完全な可能性があります。",
        sizePartial: "一部のサイズは不完全です。",
        serviceNotUnloaded: "サービスを停止できませんでした。",
        leftoversRemain: "選択した残存ファイルを削除するまでアプリは残ります。",
        selectedAppEvidence: "選択したアプリバンドル",
        signedGroupFormat: "署名グループ: %@",
        containerMetadataFormat: "コンテナメタデータ: %@",
        bundleIdentifierFormat: "バンドルID: %@",
        relatedNameFormat: "関連一致 (%@)",
        relatedNameGeneric: "名前による一致",
        recentHistoryTitle: "最近の削除履歴",
        clearHistoryButton: "履歴を消去",
        historySummaryFormat: "削除数: %1$d (%2$@)",
        historyRemovedCountFormat: "削除数: %d",
        historyFailedCountFormat: "失敗: %d"
    )

    static let ko = UninstallerEvidenceFeatureStrings(
        reviewFailed: "실패 항목 검토",
        onlyLeftovers: "잔여 파일만",
        reviewCask: "이 패키지의 모든 앱을 함께 검토하세요.",
        quitBeforeBrew: "먼저 다음 앱에 종료를 요청합니다: %@.",
        foldersUnreadable: "일부 폴더를 읽을 수 없습니다.",
        spotlightPartial: "Spotlight 결과가 불완전할 수 있습니다.",
        sizePartial: "일부 크기가 불완전합니다.",
        serviceNotUnloaded: "서비스를 중지하지 못했습니다.",
        leftoversRemain: "선택한 잔여 항목을 제거할 때까지 앱이 유지됩니다.",
        selectedAppEvidence: "선택한 앱 번들",
        signedGroupFormat: "서명된 그룹: %@",
        containerMetadataFormat: "컨테이너 메타데이터: %@",
        bundleIdentifierFormat: "번들 ID: %@",
        relatedNameFormat: "관련 일치 (%@)",
        relatedNameGeneric: "이름 일치",
        recentHistoryTitle: "최근 제거 기록",
        clearHistoryButton: "기록 지우기",
        historySummaryFormat: "제거됨: %1$d (%2$@)",
        historyRemovedCountFormat: "제거됨: %d",
        historyFailedCountFormat: "실패: %d"
    )

    static let uk = UninstallerEvidenceFeatureStrings(
        reviewFailed: "Переглянути помилки",
        onlyLeftovers: "Лише залишки",
        reviewCask: "Перевірте разом усі програми пакета.",
        quitBeforeBrew: "Спершу Hexa попросить закрити ці програми: %@.",
        foldersUnreadable: "Деякі папки недоступні.",
        spotlightPartial: "Результати Spotlight можуть бути неповними.",
        sizePartial: "Деякі розміри неповні.",
        serviceNotUnloaded: "Не вдалося вивантажити службу.",
        leftoversRemain: "Програма залишиться, доки не буде видалено вибрані залишки.",
        selectedAppEvidence: "Пакет вибраної програми",
        signedGroupFormat: "Підписана група: %@",
        containerMetadataFormat: "Метадані контейнера: %@",
        bundleIdentifierFormat: "Bundle ID: %@",
        relatedNameFormat: "Пов'язаний збіг (%@)",
        relatedNameGeneric: "Збіг за назвою",
        recentHistoryTitle: "Недавні видалення",
        clearHistoryButton: "Очистити історію",
        historySummaryFormat: "Видалено: %1$d (%2$@)",
        historyRemovedCountFormat: "Видалено: %d",
        historyFailedCountFormat: "Помилок: %d"
    )

    static let zhHans = UninstallerEvidenceFeatureStrings(
        reviewFailed: "检查失败项目",
        onlyLeftovers: "仅残留文件",
        reviewCask: "请一起检查此软件包中的所有应用。",
        quitBeforeBrew: "Hexa 将先要求以下应用退出：%@。",
        foldersUnreadable: "部分文件夹无法读取。",
        spotlightPartial: "Spotlight 结果可能不完整。",
        sizePartial: "部分大小不完整。",
        serviceNotUnloaded: "无法卸载该服务。",
        leftoversRemain: "在所选残留项目移除之前，应用会保留。",
        selectedAppEvidence: "已选择的应用包",
        signedGroupFormat: "签名组：%@",
        containerMetadataFormat: "容器元数据：%@",
        bundleIdentifierFormat: "Bundle ID：%@",
        relatedNameFormat: "关联匹配（%@）",
        relatedNameGeneric: "按名称匹配",
        recentHistoryTitle: "最近移除记录",
        clearHistoryButton: "清除历史记录",
        historySummaryFormat: "已移除：%1$d（%2$@）",
        historyRemovedCountFormat: "已移除：%d",
        historyFailedCountFormat: "失败：%d"
    )

    static let zhTW = UninstallerEvidenceFeatureStrings(
        reviewFailed: "檢查失敗項目",
        onlyLeftovers: "僅殘留檔案",
        reviewCask: "請一起檢查此套件中的所有 App。",
        quitBeforeBrew: "Hexa 會先要求以下 App 結束：%@。",
        foldersUnreadable: "部分檔案夾無法讀取。",
        spotlightPartial: "Spotlight 結果可能不完整。",
        sizePartial: "部分大小不完整。",
        serviceNotUnloaded: "無法卸載該服務。",
        leftoversRemain: "在所選殘留項目移除之前，應用程式會保留。",
        selectedAppEvidence: "已選擇的應用程式套件",
        signedGroupFormat: "簽章群組：%@",
        containerMetadataFormat: "容器詮釋資料：%@",
        bundleIdentifierFormat: "Bundle ID：%@",
        relatedNameFormat: "關聯比對（%@）",
        relatedNameGeneric: "依名稱比對",
        recentHistoryTitle: "最近移除紀錄",
        clearHistoryButton: "清除紀錄",
        historySummaryFormat: "已移除：%1$d（%2$@）",
        historyRemovedCountFormat: "已移除：%d",
        historyFailedCountFormat: "失敗：%d"
    )

    static let zhHK = UninstallerEvidenceFeatureStrings(
        reviewFailed: "檢查失敗項目",
        onlyLeftovers: "僅剩餘檔案",
        reviewCask: "請一併檢查套件內的所有 App。",
        quitBeforeBrew: "Hexa 會先要求以下 App 結束：%@。",
        foldersUnreadable: "部分資料夾無法讀取。",
        spotlightPartial: "Spotlight 結果可能不完整。",
        sizePartial: "部分大小不完整。",
        serviceNotUnloaded: "無法卸載該服務。",
        leftoversRemain: "在所選殘留項目移除之前，應用程式會保留。",
        selectedAppEvidence: "已選擇的應用程式套件",
        signedGroupFormat: "簽章群組：%@",
        containerMetadataFormat: "容器元數據：%@",
        bundleIdentifierFormat: "Bundle ID：%@",
        relatedNameFormat: "關聯匹配（%@）",
        relatedNameGeneric: "依名稱匹配",
        recentHistoryTitle: "最近移除紀錄",
        clearHistoryButton: "清除紀錄",
        historySummaryFormat: "已移除：%1$d（%2$@）",
        historyRemovedCountFormat: "已移除：%d",
        historyFailedCountFormat: "失敗：%d"
    )
}
