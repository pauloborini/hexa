// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation

/// Localized failure details, recent cleanup history, and ignore list strings for the Cleaner.
struct CleanerManagementFeatureStrings {
    let ignoreInFutureScans: String
    let failuresTitleFormat: String
    let failuresMoreFormat: String
    let failuresShowLess: String
    let failureReasonSafetyGuard: String
    let failureReasonTrashIncomplete: String
    let failureReasonMoveFailed: String
    let failureReasonFinderFailed: String
    let failureReasonTrashEntriesFailed: String
    let failureReasonIgnored: String
    let failureReasonUnknown: String
    let recentHistoryTitle: String
    let clearHistoryButton: String
    let historySourceManual: String
    let historySourceScheduled: String
    let historySourceLargeFiles: String
    let historySourceLocalModels: String
    let historyMovedFormat: String
    let historyFreedFormat: String
    let trashReviewedConfirmation: String
    let historyRemovedCountFormat: String
    let historyFailedCountFormat: String
    let historyNoBytesLabel: String
    let ignoreListSectionTitle: String
    let ignoreListCaption: String
    let ignoreListUnavailable: String
    let ignoreListEmpty: String
    let addItemsToIgnoreListButton: String
    let restoreItemButton: String
    let clearIgnoreListButton: String
    let confirmClearIgnoreTitle: String
    let confirmClearIgnoreMessage: String

    /// Returns a localized user-facing explanation for a Cleaner removal failure reason.
    func failureReasonText(for reason: JunkCleaner.FailureReason) -> String {
        switch reason {
        case .safetyGuardRefused: return failureReasonSafetyGuard
        case .removalIncomplete: return failureReasonTrashIncomplete
        case .removalFailed: return failureReasonUnknown
        case .trashEntriesFailed: return failureReasonTrashEntriesFailed
        case .ignored: return failureReasonIgnored
        case .unknown: return failureReasonUnknown
        }
    }

    /// Returns the localized source label for a persisted Cleaner history entry.
    func historySourceLabel(for source: String?) -> String {
        switch source {
        case "manual": return historySourceManual
        case "scheduled": return historySourceScheduled
        case "largeFiles": return historySourceLargeFiles
        case "localModels": return historySourceLocalModels
        default: return historySourceManual
        }
    }

    /// Formats a compact summary line for one persisted Cleaner history entry.
    func historySummary(
        removedCount: Int?,
        movedBytes: Int64?,
        freedBytes: Int64?,
        failedCount: Int?
    ) -> String {
        let moved = max(0, movedBytes ?? 0)
        let freed = max(0, freedBytes ?? 0)
        var parts: [String] = []
        if moved > 0 {
            let sizeText = ByteCountFormatter.string(fromByteCount: moved, countStyle: .file)
            parts.append(String(format: historyMovedFormat, sizeText))
        }
        if freed > 0 {
            let sizeText = ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)
            parts.append(String(format: historyFreedFormat, "≈ " + sizeText))
        }
        if parts.isEmpty {
            parts.append(historyNoBytesLabel)
        }
        let removed = max(0, removedCount ?? 0)
        parts.append(String(format: historyRemovedCountFormat, removed))
        if let failedCount, failedCount > 0 {
            parts.append(String(format: historyFailedCountFormat, failedCount))
        }
        return parts.joined(separator: " · ")
    }
}

extension FeatureStrings {
    static func cleanerManagement(_ language: AppLanguage) -> CleanerManagementFeatureStrings {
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

extension CleanerManagementFeatureStrings {
    static let enUS = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Ignore in future scans",
        failuresTitleFormat: "Items not removed: %d",
        failuresMoreFormat: "Show %d more",
        failuresShowLess: "Show fewer",
        failureReasonSafetyGuard: "Protected by safety guard",
        failureReasonTrashIncomplete: "Some items could not be deleted.",
        failureReasonMoveFailed: "Could not be moved to the Trash",
        failureReasonFinderFailed: "Finder could not remove this item",
        failureReasonTrashEntriesFailed: "Some Trash entries could not be removed",
        failureReasonIgnored: "Skipped by ignore list",
        failureReasonUnknown: "Could not be removed",
        recentHistoryTitle: "Recent cleanups",
        clearHistoryButton: "Clear history",
        historySourceManual: "Manual",
        historySourceScheduled: "Scheduled",
        historySourceLargeFiles: "Large files",
        historySourceLocalModels: "Local AI models",
        historyMovedFormat: "Moved: %@",
        historyFreedFormat: "Permanently freed: %@",
        trashReviewedConfirmation: "Trash items included in this review will be permanently deleted. Ignored items and items added after the scan will stay in the Trash.",
        historyRemovedCountFormat: "Removed: %d",
        historyFailedCountFormat: "Failed: %d",
        historyNoBytesLabel: "No bytes moved",
        ignoreListSectionTitle: "Ignore list",
        ignoreListCaption: "Items ignored from the Cleaner or Large Files are skipped in future scans until you restore them here.",
        ignoreListUnavailable: "The ignore list could not be read. Deletion is paused until the list can be read again.",
        ignoreListEmpty: "No ignored items",
        addItemsToIgnoreListButton: "Add items",
        restoreItemButton: "Restore",
        clearIgnoreListButton: "Clear list",
        confirmClearIgnoreTitle: "Clear ignore list?",
        confirmClearIgnoreMessage: "All ignored paths will be included again in future Cleaner scans."
    )

    static let ptBR = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Ignorar nas próximas varreduras",
        failuresTitleFormat: "Itens não removidos: %d",
        failuresMoreFormat: "Mostrar mais %d",
        failuresShowLess: "Mostrar menos",
        failureReasonSafetyGuard: "Protegido pela trava de segurança",
        failureReasonTrashIncomplete: "Não foi possível apagar alguns itens.",
        failureReasonMoveFailed: "Não foi possível mover para a Lixeira",
        failureReasonFinderFailed: "O Finder não conseguiu remover este item",
        failureReasonTrashEntriesFailed: "Alguns itens da Lixeira não puderam ser removidos",
        failureReasonIgnored: "Ignorado pela lista de exclusões",
        failureReasonUnknown: "Não foi possível remover",
        recentHistoryTitle: "Limpezas recentes",
        clearHistoryButton: "Limpar histórico",
        historySourceManual: "Manual",
        historySourceScheduled: "Agendada",
        historySourceLargeFiles: "Arquivos grandes",
        historySourceLocalModels: "Modelos de IA locais",
        historyMovedFormat: "Movidos: %@",
        historyFreedFormat: "Liberados permanentemente: %@",
        trashReviewedConfirmation: "Os itens da Lixeira incluídos nesta revisão serão apagados permanentemente. Os itens ignorados ou adicionados após a varredura ficam na Lixeira.",
        historyRemovedCountFormat: "Removidos: %d",
        historyFailedCountFormat: "Falhas: %d",
        historyNoBytesLabel: "Nenhum byte movido",
        ignoreListSectionTitle: "Lista de ignorados",
        ignoreListCaption: "Itens ignorados na Limpeza ou em Arquivos Grandes são pulados nas próximas varreduras até serem restaurados aqui.",
        ignoreListUnavailable: "Não foi possível ler a lista de ignorados. As exclusões estão pausadas até que a lista possa ser lida novamente.",
        ignoreListEmpty: "Nenhum item ignorado",
        addItemsToIgnoreListButton: "Adicionar itens",
        restoreItemButton: "Restaurar",
        clearIgnoreListButton: "Limpar lista",
        confirmClearIgnoreTitle: "Limpar lista de ignorados?",
        confirmClearIgnoreMessage: "Todos os caminhos ignorados voltarão a aparecer nas próximas varreduras da Limpeza."
    )

    static let es = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Ignorar en próximos análisis",
        failuresTitleFormat: "Ítems no eliminados: %d",
        failuresMoreFormat: "Mostrar %d más",
        failuresShowLess: "Mostrar menos",
        failureReasonSafetyGuard: "Protegido por el filtro de seguridad",
        failureReasonTrashIncomplete: "No se pudieron eliminar algunos elementos.",
        failureReasonMoveFailed: "No se pudo mover a la Papelera",
        failureReasonFinderFailed: "Finder no pudo eliminar este ítem",
        failureReasonTrashEntriesFailed: "Algunos elementos de la Papelera no se pudieron eliminar",
        failureReasonIgnored: "Omitido por la lista de ignorados",
        failureReasonUnknown: "No se pudo eliminar",
        recentHistoryTitle: "Limpiezas recientes",
        clearHistoryButton: "Limpiar historial",
        historySourceManual: "Manual",
        historySourceScheduled: "Programada",
        historySourceLargeFiles: "Archivos grandes",
        historySourceLocalModels: "Modelos de IA locales",
        historyMovedFormat: "Movidos: %@",
        historyFreedFormat: "Liberado de forma permanente: %@",
        trashReviewedConfirmation: "Los elementos de la papelera incluidos en esta revisión se eliminarán permanentemente. Los elementos ignorados o añadidos después del análisis permanecerán en la papelera.",
        historyRemovedCountFormat: "Eliminados: %d",
        historyFailedCountFormat: "Errores: %d",
        historyNoBytesLabel: "Sin bytes movidos",
        ignoreListSectionTitle: "Lista de ignorados",
        ignoreListCaption: "Los ítems ignorados desde Limpieza o Archivos Grandes se omiten en futuros análisis hasta que los restaures aquí.",
        ignoreListUnavailable: "No se pudo leer la lista de exclusiones. La eliminación queda en pausa hasta que pueda leerse de nuevo.",
        ignoreListEmpty: "No hay ítems ignorados",
        addItemsToIgnoreListButton: "Agregar elementos",
        restoreItemButton: "Restaurar",
        clearIgnoreListButton: "Vaciar lista",
        confirmClearIgnoreTitle: "¿Vaciar la lista de ignorados?",
        confirmClearIgnoreMessage: "Todas las rutas ignoradas volverán a incluirse en los próximos análisis de Limpieza."
    )

    static let fr = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Ignorer lors des prochaines analyses",
        failuresTitleFormat: "Éléments non supprimés : %d",
        failuresMoreFormat: "Afficher %d de plus",
        failuresShowLess: "Afficher moins",
        failureReasonSafetyGuard: "Protégé par le garde-fou de sécurité",
        failureReasonTrashIncomplete: "Certains éléments n’ont pas pu être supprimés.",
        failureReasonMoveFailed: "Impossible de déplacer vers la corbeille",
        failureReasonFinderFailed: "Le Finder n’a pas pu supprimer cet élément",
        failureReasonTrashEntriesFailed: "Certains éléments de la corbeille n’ont pas pu être supprimés",
        failureReasonIgnored: "Ignoré par la liste d’exclusions",
        failureReasonUnknown: "Impossible de supprimer",
        recentHistoryTitle: "Nettoyages récents",
        clearHistoryButton: "Effacer l’historique",
        historySourceManual: "Manuel",
        historySourceScheduled: "Planifié",
        historySourceLargeFiles: "Fichiers volumineux",
        historySourceLocalModels: "Modèles d’IA locaux",
        historyMovedFormat: "Déplacés : %@",
        historyFreedFormat: "Libéré définitivement : %@",
        trashReviewedConfirmation: "Les éléments de la corbeille inclus dans cette vérification seront supprimés définitivement. Les éléments ignorés ou ajoutés après l’analyse resteront dans la corbeille.",
        historyRemovedCountFormat: "Supprimés : %d",
        historyFailedCountFormat: "Échecs : %d",
        historyNoBytesLabel: "Aucun octet déplacé",
        ignoreListSectionTitle: "Liste d’exclusions",
        ignoreListCaption: "Les éléments ignorés depuis Nettoyage ou Fichiers volumineux sont exclus des prochaines analyses jusqu’à leur restauration ici.",
        ignoreListUnavailable: "Impossible de lire la liste des exclusions. La suppression est suspendue jusqu’à ce que la liste soit de nouveau lisible.",
        ignoreListEmpty: "Aucun élément ignoré",
        addItemsToIgnoreListButton: "Ajouter des éléments",
        restoreItemButton: "Restaurer",
        clearIgnoreListButton: "Vider la liste",
        confirmClearIgnoreTitle: "Vider la liste d’exclusions ?",
        confirmClearIgnoreMessage: "Tous les chemins ignorés seront de nouveau inclus dans les prochaines analyses de Nettoyage."
    )

    static let de = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Bei künftigen Scans ignorieren",
        failuresTitleFormat: "Nicht entfernte Objekte: %d",
        failuresMoreFormat: "%d weitere anzeigen",
        failuresShowLess: "Weniger anzeigen",
        failureReasonSafetyGuard: "Durch Schutzsperre geschützt",
        failureReasonTrashIncomplete: "Einige Objekte konnten nicht gelöscht werden.",
        failureReasonMoveFailed: "Konnte nicht in den Papierkorb bewegt werden",
        failureReasonFinderFailed: "Der Finder konnte dieses Objekt nicht entfernen",
        failureReasonTrashEntriesFailed: "Einige Papierkorb-Objekte konnten nicht entfernt werden",
        failureReasonIgnored: "Durch Ignorierliste übersprungen",
        failureReasonUnknown: "Konnte nicht entfernt werden",
        recentHistoryTitle: "Letzte Bereinigungen",
        clearHistoryButton: "Verlauf löschen",
        historySourceManual: "Manuell",
        historySourceScheduled: "Geplant",
        historySourceLargeFiles: "Große Dateien",
        historySourceLocalModels: "Lokale KI-Modelle",
        historyMovedFormat: "Bewegt: %@",
        historyFreedFormat: "Dauerhaft freigegeben: %@",
        trashReviewedConfirmation: "Die geprüften Objekte im Papierkorb werden dauerhaft gelöscht. Ignorierte oder nach dem Scan hinzugefügte Objekte bleiben im Papierkorb.",
        historyRemovedCountFormat: "Entfernt: %d",
        historyFailedCountFormat: "Fehlgeschlagen: %d",
        historyNoBytesLabel: "Keine Bytes bewegt",
        ignoreListSectionTitle: "Ignorierliste",
        ignoreListCaption: "Objekte, die unter „Aufräumen“ oder bei Großen Dateien ignoriert wurden, werden bei künftigen Scans übersprungen, bis du sie hier wiederherstellst.",
        ignoreListUnavailable: "Die Ausnahmeliste konnte nicht gelesen werden. Das Löschen ist pausiert, bis die Liste wieder lesbar ist.",
        ignoreListEmpty: "Keine ignorierten Objekte",
        addItemsToIgnoreListButton: "Elemente hinzufügen",
        restoreItemButton: "Wiederherstellen",
        clearIgnoreListButton: "Liste leeren",
        confirmClearIgnoreTitle: "Ignorierliste leeren?",
        confirmClearIgnoreMessage: "Alle ignorierten Pfade werden bei künftigen Scans unter „Aufräumen“ wieder berücksichtigt."
    )

    static let it = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Ignora nelle prossime scansioni",
        failuresTitleFormat: "Elementi non rimossi: %d",
        failuresMoreFormat: "Mostra altri %d",
        failuresShowLess: "Mostra meno",
        failureReasonSafetyGuard: "Protetto dal blocco di sicurezza",
        failureReasonTrashIncomplete: "Impossibile eliminare alcuni elementi.",
        failureReasonMoveFailed: "Impossibile spostare nel Cestino",
        failureReasonFinderFailed: "Il Finder non è riuscito a rimuovere questo elemento",
        failureReasonTrashEntriesFailed: "Alcuni elementi del Cestino non sono stati rimossi",
        failureReasonIgnored: "Saltato dalla lista ignorati",
        failureReasonUnknown: "Impossibile rimuovere",
        recentHistoryTitle: "Pulizie recenti",
        clearHistoryButton: "Cancella cronologia",
        historySourceManual: "Manuale",
        historySourceScheduled: "Programmata",
        historySourceLargeFiles: "File di grandi dimensioni",
        historySourceLocalModels: "Modelli IA locali",
        historyMovedFormat: "Spostati: %@",
        historyFreedFormat: "Liberati definitivamente: %@",
        trashReviewedConfirmation: "Gli elementi del Cestino inclusi in questa verifica verranno eliminati definitivamente. Gli elementi ignorati o aggiunti dopo la scansione resteranno nel Cestino.",
        historyRemovedCountFormat: "Rimossi: %d",
        historyFailedCountFormat: "Non riusciti: %d",
        historyNoBytesLabel: "Nessun byte spostato",
        ignoreListSectionTitle: "Lista ignorati",
        ignoreListCaption: "Gli elementi ignorati da Pulizia o da File di grandi dimensioni vengono saltati nelle scansioni future finché non li ripristini qui.",
        ignoreListUnavailable: "Impossibile leggere l’elenco delle esclusioni. L’eliminazione è sospesa finché l’elenco non sarà di nuovo leggibile.",
        ignoreListEmpty: "Nessun elemento ignorato",
        addItemsToIgnoreListButton: "Aggiungi elementi",
        restoreItemButton: "Ripristina",
        clearIgnoreListButton: "Svuota lista",
        confirmClearIgnoreTitle: "Svuotare la lista ignorati?",
        confirmClearIgnoreMessage: "Tutti i percorsi ignorati verranno inclusi di nuovo nelle prossime scansioni di Pulizia."
    )

    static let tr = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Gelecek taramalarda yoksay",
        failuresTitleFormat: "Kaldırılamayan öğeler: %d",
        failuresMoreFormat: "%d tane daha göster",
        failuresShowLess: "Daha az göster",
        failureReasonSafetyGuard: "Güvenlik koruması tarafından engellendi",
        failureReasonTrashIncomplete: "Bazı öğeler silinemedi.",
        failureReasonMoveFailed: "Çöp Sepeti’ne taşınamadı",
        failureReasonFinderFailed: "Finder bu öğeyi kaldıramadı",
        failureReasonTrashEntriesFailed: "Bazı Çöp Sepeti öğeleri kaldırılamadı",
        failureReasonIgnored: "Yoksayılanlar listesi nedeniyle atlandı",
        failureReasonUnknown: "Kaldırılamadı",
        recentHistoryTitle: "Son temizlikler",
        clearHistoryButton: "Geçmişi temizle",
        historySourceManual: "Elle",
        historySourceScheduled: "Zamanlanmış",
        historySourceLargeFiles: "Büyük dosyalar",
        historySourceLocalModels: "Yerel YZ modelleri",
        historyMovedFormat: "Taşınan: %@",
        historyFreedFormat: "Kalıcı olarak boşaltılan: %@",
        trashReviewedConfirmation: "Bu incelemeye dahil edilen Çöp Kutusu öğeleri kalıcı olarak silinecek. Yok sayılan veya taramadan sonra eklenen öğeler Çöp Kutusu’nda kalacak.",
        historyRemovedCountFormat: "Kaldırılan: %d",
        historyFailedCountFormat: "Başarısız: %d",
        historyNoBytesLabel: "Taşınan bayt yok",
        ignoreListSectionTitle: "Yoksayılanlar listesi",
        ignoreListCaption: "Temizlik veya Büyük Dosyalar’dan yoksayılan öğeler, buradan geri yüklenene kadar gelecek taramalarda atlanır.",
        ignoreListUnavailable: "Yoksayılanlar listesi okunamadı. Liste yeniden okunana kadar silme duraklatıldı.",
        ignoreListEmpty: "Yoksayılan öğe yok",
        addItemsToIgnoreListButton: "Öğe ekle",
        restoreItemButton: "Geri yükle",
        clearIgnoreListButton: "Listeyi temizle",
        confirmClearIgnoreTitle: "Yoksayılanlar listesi temizlensin mi?",
        confirmClearIgnoreMessage: "Yoksayılan tüm yollar gelecek Temizlik taramalarına yeniden dahil edilecek."
    )

    static let ru = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Игнорировать при следующих проверках",
        failuresTitleFormat: "Не удалены: %d",
        failuresMoreFormat: "Показать ещё %d",
        failuresShowLess: "Свернуть",
        failureReasonSafetyGuard: "Защищено проверкой безопасности",
        failureReasonTrashIncomplete: "Не удалось удалить некоторые объекты.",
        failureReasonMoveFailed: "Не удалось переместить в Корзину",
        failureReasonFinderFailed: "Finder не смог удалить этот объект",
        failureReasonTrashEntriesFailed: "Некоторые объекты в Корзине не удалось удалить",
        failureReasonIgnored: "Пропущено по списку исключений",
        failureReasonUnknown: "Не удалось удалить",
        recentHistoryTitle: "Недавние очистки",
        clearHistoryButton: "Очистить историю",
        historySourceManual: "Вручную",
        historySourceScheduled: "По расписанию",
        historySourceLargeFiles: "Большие файлы",
        historySourceLocalModels: "Локальные модели ИИ",
        historyMovedFormat: "Перемещено: %@",
        historyFreedFormat: "Освобождено безвозвратно: %@",
        trashReviewedConfirmation: "Объекты корзины, включённые в эту проверку, будут удалены безвозвратно. Игнорируемые и добавленные после проверки объекты останутся в корзине.",
        historyRemovedCountFormat: "Удалено: %d",
        historyFailedCountFormat: "Ошибок: %d",
        historyNoBytesLabel: "0 байт перемещено",
        ignoreListSectionTitle: "Список исключений",
        ignoreListCaption: "Объекты, исключённые в Очистке или разделе больших файлов, пропускаются при следующих проверках, пока вы не восстановите их здесь.",
        ignoreListUnavailable: "Не удалось прочитать список исключений. Удаление приостановлено до восстановления доступа к списку.",
        ignoreListEmpty: "Нет исключённых объектов",
        addItemsToIgnoreListButton: "Добавить элементы",
        restoreItemButton: "Восстановить",
        clearIgnoreListButton: "Очистить список",
        confirmClearIgnoreTitle: "Очистить список исключений?",
        confirmClearIgnoreMessage: "Все исключённые пути снова будут учитываться при следующих проверках Очистки."
    )

    static let sk = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Ignorovať pri ďalších kontrolách",
        failuresTitleFormat: "Neodstránené položky: %d",
        failuresMoreFormat: "Zobraziť ďalšie (%d)",
        failuresShowLess: "Zobraziť menej",
        failureReasonSafetyGuard: "Chránené bezpečnostnou kontrolou",
        failureReasonTrashIncomplete: "Niektoré položky sa nepodarilo odstrániť.",
        failureReasonMoveFailed: "Nepodarilo sa presunúť do Koša",
        failureReasonFinderFailed: "Finder nedokázal odstrániť túto položku",
        failureReasonTrashEntriesFailed: "Niektoré položky z Koša sa nepodarilo odstrániť",
        failureReasonIgnored: "Preskočené zoznamom ignorovaných",
        failureReasonUnknown: "Nepodarilo sa odstrániť",
        recentHistoryTitle: "Nedávne čistenia",
        clearHistoryButton: "Vymazať históriu",
        historySourceManual: "Ručné",
        historySourceScheduled: "Plánované",
        historySourceLargeFiles: "Veľké súbory",
        historySourceLocalModels: "Lokálne AI modely",
        historyMovedFormat: "Presunuté: %@",
        historyFreedFormat: "Trvalo uvoľnené: %@",
        trashReviewedConfirmation: "Položky koša zahrnuté v tejto kontrole sa natrvalo odstránia. Ignorované položky a položky pridané po kontrole zostanú v koši.",
        historyRemovedCountFormat: "Odstránené: %d",
        historyFailedCountFormat: "Zlyhané: %d",
        historyNoBytesLabel: "Žiadne presunuté bajty",
        ignoreListSectionTitle: "Zoznam ignorovaných",
        ignoreListCaption: "Položky ignorované z Čistenia alebo Veľkých súborov sa pri ďalších kontrolách preskočia, kým ich tu neobnovíte.",
        ignoreListUnavailable: "Zoznam výnimiek sa nepodarilo prečítať. Odstraňovanie je pozastavené, kým nebude zoznam znova čitateľný.",
        ignoreListEmpty: "Žiadne ignorované položky",
        addItemsToIgnoreListButton: "Pridať položky",
        restoreItemButton: "Obnoviť",
        clearIgnoreListButton: "Vyprázdniť zoznam",
        confirmClearIgnoreTitle: "Vyprázdniť zoznam ignorovaných?",
        confirmClearIgnoreMessage: "Všetky ignorované cesty sa budú pri ďalších kontrolách Čistenia znova zahŕňať."
    )

    static let ja = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "今後のスキャンで除外",
        failuresTitleFormat: "削除できなかった項目: %d",
        failuresMoreFormat: "さらに %d 件を表示",
        failuresShowLess: "表示を減らす",
        failureReasonSafetyGuard: "安全ガードにより保護されています",
        failureReasonTrashIncomplete: "一部の項目を削除できませんでした。",
        failureReasonMoveFailed: "ゴミ箱に移動できませんでした",
        failureReasonFinderFailed: "Finder でこの項目を削除できませんでした",
        failureReasonTrashEntriesFailed: "ゴミ箱内の一部の項目を削除できませんでした",
        failureReasonIgnored: "除外リストによりスキップされました",
        failureReasonUnknown: "削除できませんでした",
        recentHistoryTitle: "最近のクリーンアップ",
        clearHistoryButton: "履歴を消去",
        historySourceManual: "手動",
        historySourceScheduled: "スケジュール",
        historySourceLargeFiles: "大容量ファイル",
        historySourceLocalModels: "ローカル AI モデル",
        historyMovedFormat: "移動済み: %@",
        historyFreedFormat: "完全に解放した容量: %@",
        trashReviewedConfirmation: "今回の確認に含まれるゴミ箱の項目は完全に削除されます。除外した項目とスキャン後に追加された項目はゴミ箱に残ります。",
        historyRemovedCountFormat: "削除数: %d",
        historyFailedCountFormat: "失敗: %d",
        historyNoBytesLabel: "移動サイズなし",
        ignoreListSectionTitle: "除外リスト",
        ignoreListCaption: "クリーンアップまたは大容量ファイルで除外した項目は、ここで復元するまで今後のスキャンでスキップされます。",
        ignoreListUnavailable: "除外リストを読み込めません。再び読み込めるまで削除を一時停止します。",
        ignoreListEmpty: "除外中の項目はありません",
        addItemsToIgnoreListButton: "項目を追加",
        restoreItemButton: "復元",
        clearIgnoreListButton: "リストを消去",
        confirmClearIgnoreTitle: "除外リストを消去しますか？",
        confirmClearIgnoreMessage: "除外されていたすべてのパスが、今後のクリーンアップのスキャンに再び含まれます。"
    )

    static let ko = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "다음 스캔에서 제외",
        failuresTitleFormat: "제거되지 않은 항목: %d",
        failuresMoreFormat: "%d개 더 보기",
        failuresShowLess: "간략히 보기",
        failureReasonSafetyGuard: "안전 보호 장치에 의해 차단됨",
        failureReasonTrashIncomplete: "일부 항목을 삭제할 수 없습니다.",
        failureReasonMoveFailed: "휴지통으로 이동할 수 없음",
        failureReasonFinderFailed: "Finder에서 이 항목을 제거할 수 없음",
        failureReasonTrashEntriesFailed: "휴지통의 일부 항목을 제거할 수 없음",
        failureReasonIgnored: "제외 목록으로 인해 건너뜀",
        failureReasonUnknown: "제거할 수 없음",
        recentHistoryTitle: "최근 정리 기록",
        clearHistoryButton: "기록 지우기",
        historySourceManual: "수동",
        historySourceScheduled: "예약됨",
        historySourceLargeFiles: "대용량 파일",
        historySourceLocalModels: "로컬 AI 모델",
        historyMovedFormat: "이동됨: %@",
        historyFreedFormat: "영구적으로 확보한 공간: %@",
        trashReviewedConfirmation: "이번 검토에 포함된 휴지통 항목이 영구 삭제됩니다. 무시한 항목과 스캔 후 추가된 항목은 휴지통에 남습니다.",
        historyRemovedCountFormat: "제거됨: %d",
        historyFailedCountFormat: "실패: %d",
        historyNoBytesLabel: "이동된 바이트 없음",
        ignoreListSectionTitle: "제외 목록",
        ignoreListCaption: "정리나 대용량 파일에서 제외한 항목은 여기에서 복원할 때까지 다음 스캔에서 건너뜁니다.",
        ignoreListUnavailable: "제외 목록을 읽을 수 없습니다. 목록을 다시 읽을 수 있을 때까지 삭제가 중단됩니다.",
        ignoreListEmpty: "제외된 항목이 없습니다",
        addItemsToIgnoreListButton: "항목 추가",
        restoreItemButton: "복원",
        clearIgnoreListButton: "목록 비우기",
        confirmClearIgnoreTitle: "제외 목록을 비울까요?",
        confirmClearIgnoreMessage: "제외된 모든 경로가 다음 정리 스캔에 다시 포함됩니다."
    )

    static let uk = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "Ігнорувати під час наступних перевірок",
        failuresTitleFormat: "Не видалено: %d",
        failuresMoreFormat: "Показати ще %d",
        failuresShowLess: "Згорнути",
        failureReasonSafetyGuard: "Захищено перевіркою безпеки",
        failureReasonTrashIncomplete: "Не вдалося видалити деякі елементи.",
        failureReasonMoveFailed: "Не вдалося перемістити в Смітник",
        failureReasonFinderFailed: "Finder не зміг видалити цей елемент",
        failureReasonTrashEntriesFailed: "Деякі елементи у Смітнику не вдалося видалити",
        failureReasonIgnored: "Пропущено за списком винятків",
        failureReasonUnknown: "Не вдалося видалити",
        recentHistoryTitle: "Недавні очищення",
        clearHistoryButton: "Очистити історію",
        historySourceManual: "Вручну",
        historySourceScheduled: "За розкладом",
        historySourceLargeFiles: "Великі файли",
        historySourceLocalModels: "Локальні моделі ШІ",
        historyMovedFormat: "Переміщено: %@",
        historyFreedFormat: "Звільнено остаточно: %@",
        trashReviewedConfirmation: "Об’єкти Смітника, включені до цієї перевірки, буде видалено остаточно. Ігноровані й додані після сканування об’єкти залишаться в Смітнику.",
        historyRemovedCountFormat: "Видалено: %d",
        historyFailedCountFormat: "Помилок: %d",
        historyNoBytesLabel: "0 байт переміщено",
        ignoreListSectionTitle: "Список винятків",
        ignoreListCaption: "Елементи, виключені в Очищенні або розділі великих файлів, пропускаються під час наступних перевірок, доки ви не відновите їх тут.",
        ignoreListUnavailable: "Не вдалося прочитати список винятків. Видалення призупинено до відновлення доступу до списку.",
        ignoreListEmpty: "Немає виключених елементів",
        addItemsToIgnoreListButton: "Додати елементи",
        restoreItemButton: "Відновити",
        clearIgnoreListButton: "Очистити список",
        confirmClearIgnoreTitle: "Очистити список винятків?",
        confirmClearIgnoreMessage: "Усі виключені шляхи знову враховуватимуться під час наступних перевірок Очищення."
    )

    static let zhHans = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "在后续扫描中忽略",
        failuresTitleFormat: "未能移除的项目：%d",
        failuresMoreFormat: "展开其余 %d 项",
        failuresShowLess: "收起",
        failureReasonSafetyGuard: "受安全保护机制拦截",
        failureReasonTrashIncomplete: "部分项目无法删除。",
        failureReasonMoveFailed: "无法移到废纸篓",
        failureReasonFinderFailed: "访达无法移除此项目",
        failureReasonTrashEntriesFailed: "废纸篓中的部分项目无法移除",
        failureReasonIgnored: "已被忽略列表跳过",
        failureReasonUnknown: "无法移除",
        recentHistoryTitle: "最近清理记录",
        clearHistoryButton: "清除历史记录",
        historySourceManual: "手动",
        historySourceScheduled: "定时",
        historySourceLargeFiles: "大文件",
        historySourceLocalModels: "本地 AI 模型",
        historyMovedFormat: "已移动：%@",
        historyFreedFormat: "永久释放：%@",
        trashReviewedConfirmation: "本次检查中选中的废纸篓项目将被永久删除。已忽略的项目和扫描后添加的项目将保留在废纸篓中。",
        historyRemovedCountFormat: "已移除：%d",
        historyFailedCountFormat: "失败：%d",
        historyNoBytesLabel: "未移动字节",
        ignoreListSectionTitle: "忽略列表",
        ignoreListCaption: "从“清理”或大文件中忽略的项目会在后续扫描中跳过，直到你在此恢复它们。",
        ignoreListUnavailable: "无法读取忽略列表。删除操作已暂停，直到列表可再次读取。",
        ignoreListEmpty: "没有已忽略的项目",
        addItemsToIgnoreListButton: "添加项目",
        restoreItemButton: "恢复",
        clearIgnoreListButton: "清空列表",
        confirmClearIgnoreTitle: "要清空忽略列表吗？",
        confirmClearIgnoreMessage: "所有已忽略的路径将在后续“清理”扫描中重新纳入。"
    )

    static let zhTW = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "在後續掃描中忽略",
        failuresTitleFormat: "未能移除的項目：%d",
        failuresMoreFormat: "顯示其餘 %d 項",
        failuresShowLess: "收合",
        failureReasonSafetyGuard: "受安全保護機制攔截",
        failureReasonTrashIncomplete: "無法刪除部分項目。",
        failureReasonMoveFailed: "無法移到垃圾桶",
        failureReasonFinderFailed: "Finder 無法移除此項目",
        failureReasonTrashEntriesFailed: "垃圾桶中的部分項目無法移除",
        failureReasonIgnored: "已被忽略清單略過",
        failureReasonUnknown: "無法移除",
        recentHistoryTitle: "最近清理紀錄",
        clearHistoryButton: "清除紀錄",
        historySourceManual: "手動",
        historySourceScheduled: "排程",
        historySourceLargeFiles: "大型檔案",
        historySourceLocalModels: "本機 AI 模型",
        historyMovedFormat: "已移動：%@",
        historyFreedFormat: "永久釋放：%@",
        trashReviewedConfirmation: "這次檢查中選取的垃圾桶項目將永久刪除。已忽略的項目和掃描後加入的項目會保留在垃圾桶中。",
        historyRemovedCountFormat: "已移除：%d",
        historyFailedCountFormat: "失敗：%d",
        historyNoBytesLabel: "未移動位元組",
        ignoreListSectionTitle: "忽略清單",
        ignoreListCaption: "從「清理」或大型檔案中忽略的項目會在後續掃描中略過，直到你在這裡還原它們。",
        ignoreListUnavailable: "無法讀取忽略清單。刪除操作已暫停，直到清單可再次讀取。",
        ignoreListEmpty: "沒有已忽略的項目",
        addItemsToIgnoreListButton: "添加項目",
        restoreItemButton: "還原",
        clearIgnoreListButton: "清空清單",
        confirmClearIgnoreTitle: "要清空忽略清單嗎？",
        confirmClearIgnoreMessage: "所有已忽略的路徑將在後續「清理」掃描中重新納入。"
    )

    static let zhHK = CleanerManagementFeatureStrings(
        ignoreInFutureScans: "在之後掃描中忽略",
        failuresTitleFormat: "未能移除嘅項目：%d",
        failuresMoreFormat: "顯示其餘 %d 項",
        failuresShowLess: "收起",
        failureReasonSafetyGuard: "受安全保護機制攔截",
        failureReasonTrashIncomplete: "部分項目無法刪除。",
        failureReasonMoveFailed: "無法移至垃圾桶",
        failureReasonFinderFailed: "Finder 無法移除此項目",
        failureReasonTrashEntriesFailed: "垃圾桶入面嘅部分項目無法移除",
        failureReasonIgnored: "已被忽略清單略過",
        failureReasonUnknown: "無法移除",
        recentHistoryTitle: "最近清理紀錄",
        clearHistoryButton: "清除紀錄",
        historySourceManual: "手動",
        historySourceScheduled: "排程",
        historySourceLargeFiles: "大型檔案",
        historySourceLocalModels: "本機 AI 模型",
        historyMovedFormat: "已移動：%@",
        historyFreedFormat: "永久釋放：%@",
        trashReviewedConfirmation: "這次檢查中選取的廢紙簍項目將永久刪除。已忽略的項目和掃描後加入的項目會保留在廢紙簍中。",
        historyRemovedCountFormat: "已移除：%d",
        historyFailedCountFormat: "失敗：%d",
        historyNoBytesLabel: "未移動位元組",
        ignoreListSectionTitle: "忽略清單",
        ignoreListCaption: "從「清理」或大型檔案忽略嘅項目會喺之後掃描中略過，直至你喺呢度還原佢哋。",
        ignoreListUnavailable: "無法讀取忽略清單。刪除操作已暫停，直至可再次讀取清單。",
        ignoreListEmpty: "沒有已忽略嘅項目",
        addItemsToIgnoreListButton: "添加項目",
        restoreItemButton: "還原",
        clearIgnoreListButton: "清空清單",
        confirmClearIgnoreTitle: "要清空忽略清單嗎？",
        confirmClearIgnoreMessage: "所有已忽略嘅路徑會喺之後「清理」掃描中重新納入。"
    )
}
