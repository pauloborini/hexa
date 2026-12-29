// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

struct WorkspaceStrings {
    let title: String
    let search: String
    let open: String
    let quick: String
    let viewUpdates: String
    let operation: String
    let capture: String
    let history: String
    let system: String
    let general: String
    let features: String
    let about: String

    static func localized(_ language: AppLanguage) -> Self {
        switch language {
        case .ptBR:
            return Self(
                title: "Recursos", search: "Buscar recurso ou ajuste", open: "Abrir hexa",
                quick: "Acesso rápido", viewUpdates: "Ver atualizações",
                operation: "Operação",
                capture: "Captura", history: "Histórico",
                system: "Ajustes", general: "Geral", features: "Recursos", about: "Sobre"
            )
        case .enUS:
            return Self(
                title: "Features", search: "Search features or settings", open: "Open hexa",
                quick: "Quick access", viewUpdates: "View updates",
                operation: "Operation",
                capture: "Capture", history: "History",
                system: "Settings", general: "General", features: "Features", about: "About"
            )
        case .tr:
            return Self(
                title: "Özellikler", search: "Özellik veya ayar ara", open: "hexa’yı aç",
                quick: "Hızlı erişim", viewUpdates: "Güncellemeleri gör",
                operation: "İşlem",
                capture: "Yakalama", history: "Geçmiş",
                system: "Ayarlar", general: "Genel", features: "Özellikler", about: "Hakkında"
            )
        case .ru:
            return Self(
                title: "Функции", search: "Поиск функций или настроек", open: "Открыть hexa",
                quick: "Быстрый доступ", viewUpdates: "Посмотреть обновления",
                operation: "Операция",
                capture: "Захват", history: "История",
                system: "Настройки", general: "Основные", features: "Функции", about: "О программе"
            )
        case .es:
            return Self(
                title: "Funciones", search: "Buscar función o ajuste", open: "Abrir hexa",
                quick: "Acceso rápido", viewUpdates: "Ver actualizaciones",
                operation: "Operación",
                capture: "Captura", history: "Historial",
                system: "Ajustes", general: "General", features: "Funciones", about: "Acerca de"
            )
        case .sk:
            return Self(
                title: "Funkcie", search: "Hľadať funkciu alebo nastavenie", open: "Otvoriť hexa",
                quick: "Rýchly prístup", viewUpdates: "Zobraziť aktualizácie",
                operation: "Operácia",
                capture: "Zachytenie", history: "História",
                system: "Nastavenia", general: "Všeobecné", features: "Funkcie", about: "O aplikácii"
            )
        case .de:
            return Self(
                title: "Funktionen", search: "Funktion oder Einstellung suchen", open: "hexa öffnen",
                quick: "Schnellzugriff", viewUpdates: "Updates anzeigen",
                operation: "Bedienung",
                capture: "Aufnahme", history: "Verlauf",
                system: "Einstellungen", general: "Allgemein", features: "Funktionen", about: "Über"
            )
        case .fr:
            return Self(
                title: "Fonctions", search: "Rechercher une fonction ou un réglage", open: "Ouvrir hexa",
                quick: "Accès rapide", viewUpdates: "Voir les mises à jour",
                operation: "Opération",
                capture: "Capture", history: "Historique",
                system: "Réglages", general: "Général", features: "Fonctions", about: "À propos"
            )
        case .it:
            return Self(
                title: "Funzioni", search: "Cerca funzione o impostazione", open: "Apri hexa",
                quick: "Accesso rapido", viewUpdates: "Vedi aggiornamenti",
                operation: "Operazione",
                capture: "Cattura", history: "Cronologia",
                system: "Impostazioni", general: "Generali", features: "Funzioni", about: "Info"
            )
        case .ja:
            return Self(
                title: "機能", search: "機能または設定を検索", open: "hexaを開く",
                quick: "クイックアクセス", viewUpdates: "アップデートを表示",
                operation: "操作",
                capture: "キャプチャ", history: "履歴",
                system: "設定", general: "一般", features: "機能", about: "情報"
            )
        case .ko:
            return Self(
                title: "기능", search: "기능 또는 설정 검색", open: "hexa 열기",
                quick: "빠른 접근", viewUpdates: "업데이트 보기",
                operation: "작업",
                capture: "캡처", history: "기록",
                system: "설정", general: "일반", features: "기능", about: "정보"
            )
        case .uk:
            return Self(
                title: "Функції", search: "Пошук функцій або налаштувань", open: "Відкрити hexa",
                quick: "Швидкий доступ", viewUpdates: "Переглянути оновлення",
                operation: "Операція",
                capture: "Захоплення", history: "Історія",
                system: "Налаштування", general: "Загальні", features: "Функції", about: "Про програму"
            )
        case .zhHans:
            return Self(
                title: "功能", search: "搜索功能或设置", open: "打开 hexa",
                quick: "快捷访问", viewUpdates: "查看更新",
                operation: "操作",
                capture: "截取", history: "历史",
                system: "设置", general: "通用", features: "功能", about: "关于"
            )
        case .zhTW:
            return Self(
                title: "功能", search: "搜尋功能或設定", open: "開啟 hexa",
                quick: "快速存取", viewUpdates: "查看更新",
                operation: "操作",
                capture: "擷取", history: "歷史",
                system: "設定", general: "一般", features: "功能", about: "關於"
            )
        case .zhHK:
            return Self(
                title: "功能", search: "搜尋功能或設定", open: "開啟 hexa",
                quick: "快速存取", viewUpdates: "查看更新",
                operation: "操作",
                capture: "擷取", history: "歷史",
                system: "設定", general: "一般", features: "功能", about: "關於"
            )
        }
    }
}

struct ActivityStrings {
    let title: String
    let active: String
    let finished: String
    let waiting: String
    let partial: String
    let clear: String
    let calculating: String
    let external: String
    let attemptFormat: String
    let waitingForQuit: String
    let reopening: String
    let expired: String
    let ejected: String
    let stopping: String
    let unconfirmed: String

    func attempt(_ number: Int) -> String {
        String(format: attemptFormat, number)
    }

    static func localized(_ language: AppLanguage) -> Self {
        switch language {
        case .ptBR:
            return Self(title: "Atividades", active: "Em andamento", finished: "Finalizadas", waiting: "Aguardando você", partial: "Concluída parcialmente", clear: "Limpar finalizadas",
                        calculating: "Calculando espaço…", external: "Atualização externa", attemptFormat: "Tentativa %d",
                        waitingForQuit: "Aguardando o app fechar", reopening: "Reabrindo…", expired: "Prazo esgotado", ejected: "Ejetado",
                        stopping: "Interrompendo…", unconfirmed: "Atualização não confirmada")
        case .enUS:
            return Self(title: "Activities", active: "In progress", finished: "Finished", waiting: "Waiting for you", partial: "Partially completed", clear: "Clear finished",
                        calculating: "Calculating space…", external: "External update", attemptFormat: "Attempt %d",
                        waitingForQuit: "Waiting for the app to quit", reopening: "Reopening…", expired: "Timed out", ejected: "Ejected",
                        stopping: "Stopping…", unconfirmed: "Update not confirmed")
        case .tr:
            return Self(title: "Etkinlikler", active: "Devam ediyor", finished: "Bitenler", waiting: "Sizi bekliyor", partial: "Kısmen tamamlandı", clear: "Bitenleri temizle",
                        calculating: "Alan hesaplanıyor…", external: "Harici güncelleme", attemptFormat: "%d. deneme",
                        waitingForQuit: "Uygulamanın kapanması bekleniyor", reopening: "Yeniden açılıyor…", expired: "Süre doldu", ejected: "Çıkarıldı",
                        stopping: "Durduruluyor…", unconfirmed: "Güncelleme doğrulanamadı")
        case .ru:
            return Self(title: "Действия", active: "Выполняются", finished: "Завершённые", waiting: "Ожидают вашего ответа", partial: "Выполнено частично", clear: "Очистить завершённые",
                        calculating: "Расчёт места…", external: "Внешнее обновление", attemptFormat: "Попытка %d",
                        waitingForQuit: "Ожидание закрытия приложения", reopening: "Повторное открытие…", expired: "Время ожидания истекло", ejected: "Извлечён",
                        stopping: "Остановка…", unconfirmed: "Обновление не подтверждено")
        case .es:
            return Self(title: "Actividades", active: "En curso", finished: "Finalizadas", waiting: "Esperando tu respuesta", partial: "Completada parcialmente", clear: "Borrar finalizadas",
                        calculating: "Calculando espacio…", external: "Actualización externa", attemptFormat: "Intento %d",
                        waitingForQuit: "Esperando a que se cierre la app", reopening: "Volviendo a abrir…", expired: "Tiempo de espera agotado", ejected: "Expulsado",
                        stopping: "Deteniendo…", unconfirmed: "Actualización sin confirmar")
        case .sk:
            return Self(title: "Aktivity", active: "Prebiehajú", finished: "Ukončené", waiting: "Čakajú na vás", partial: "Čiastočne dokončené", clear: "Vymazať ukončené",
                        calculating: "Výpočet miesta…", external: "Externá aktualizácia", attemptFormat: "Pokus %d",
                        waitingForQuit: "Čaká sa na ukončenie aplikácie", reopening: "Opätovné otváranie…", expired: "Čas vypršal", ejected: "Vysunutý",
                        stopping: "Zastavuje sa…", unconfirmed: "Aktualizácia nepotvrdená")
        case .de:
            return Self(title: "Aktivitäten", active: "In Bearbeitung", finished: "Beendet", waiting: "Warten auf dich", partial: "Teilweise abgeschlossen", clear: "Beendete entfernen",
                        calculating: "Speicher wird berechnet…", external: "Externes Update", attemptFormat: "Versuch %d",
                        waitingForQuit: "Warten auf das Beenden der App", reopening: "Wird erneut geöffnet…", expired: "Zeitüberschreitung", ejected: "Ausgeworfen",
                        stopping: "Wird gestoppt…", unconfirmed: "Update nicht bestätigt")
        case .fr:
            return Self(title: "Activités", active: "En cours", finished: "Terminées", waiting: "En attente de votre réponse", partial: "Partiellement terminée", clear: "Effacer les activités terminées",
                        calculating: "Calcul de l’espace…", external: "Mise à jour externe", attemptFormat: "Tentative %d",
                        waitingForQuit: "En attente de la fermeture de l’app", reopening: "Réouverture…", expired: "Délai dépassé", ejected: "Éjecté",
                        stopping: "Arrêt en cours…", unconfirmed: "Mise à jour non confirmée")
        case .it:
            return Self(title: "Attività", active: "In corso", finished: "Terminate", waiting: "In attesa di conferma", partial: "Completata in parte", clear: "Cancella le attività terminate",
                        calculating: "Calcolo dello spazio…", external: "Aggiornamento esterno", attemptFormat: "Tentativo %d",
                        waitingForQuit: "In attesa della chiusura dell’app", reopening: "Riapertura…", expired: "Tempo scaduto", ejected: "Espulso",
                        stopping: "Interruzione…", unconfirmed: "Aggiornamento non confermato")
        case .ja:
            return Self(title: "アクティビティ", active: "進行中", finished: "終了済み", waiting: "操作待ち", partial: "一部完了", clear: "終了済みを消去",
                        calculating: "容量を計算中…", external: "外部アップデート", attemptFormat: "試行 %d 回目",
                        waitingForQuit: "アプリの終了を待機中", reopening: "再起動中…", expired: "タイムアウト", ejected: "取り出し済み",
                        stopping: "停止中…", unconfirmed: "アップデート未確認")
        case .ko:
            return Self(title: "활동", active: "진행 중", finished: "종료됨", waiting: "사용자 응답 대기", partial: "일부 완료", clear: "종료된 활동 지우기",
                        calculating: "공간 계산 중…", external: "외부 업데이트", attemptFormat: "%d번째 시도",
                        waitingForQuit: "앱 종료 대기 중", reopening: "다시 여는 중…", expired: "시간 초과", ejected: "추출됨",
                        stopping: "중지 중…", unconfirmed: "업데이트 미확인")
        case .uk:
            return Self(title: "Дії", active: "Виконуються", finished: "Завершені", waiting: "Очікують вашої відповіді", partial: "Виконано частково", clear: "Очистити завершені",
                        calculating: "Обчислення місця…", external: "Зовнішнє оновлення", attemptFormat: "Спроба %d",
                        waitingForQuit: "Очікування закриття програми", reopening: "Повторне відкриття…", expired: "Час очікування минув", ejected: "Вилучено",
                        stopping: "Зупинення…", unconfirmed: "Оновлення не підтверджено")
        case .zhHans:
            return Self(title: "活动", active: "进行中", finished: "已结束", waiting: "等待你的操作", partial: "部分完成", clear: "清除已结束的活动",
                        calculating: "正在计算空间…", external: "外部更新", attemptFormat: "第 %d 次尝试",
                        waitingForQuit: "等待应用退出", reopening: "正在重新打开…", expired: "等待超时", ejected: "已推出",
                        stopping: "正在停止…", unconfirmed: "更新未确认")
        case .zhTW:
            return Self(title: "活動", active: "進行中", finished: "已結束", waiting: "等待你的操作", partial: "部分完成", clear: "清除已結束的活動",
                        calculating: "正在計算空間…", external: "外部更新", attemptFormat: "第 %d 次嘗試",
                        waitingForQuit: "等待 App 結束", reopening: "正在重新開啟…", expired: "等待逾時", ejected: "已退出",
                        stopping: "正在停止…", unconfirmed: "更新未確認")
        case .zhHK:
            return Self(title: "活動", active: "進行中", finished: "已結束", waiting: "等候你的操作", partial: "部分完成", clear: "清除已結束的活動",
                        calculating: "正在計算空間…", external: "外部更新", attemptFormat: "第 %d 次嘗試",
                        waitingForQuit: "等待 App 結束", reopening: "正在重新開啟…", expired: "等待逾時", ejected: "已退出",
                        stopping: "正在停止…", unconfirmed: "更新未確認")
        }
    }
}
