import Foundation

struct DictationMode: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var icon: String
    var isBuiltIn: Bool
    var useLLM: Bool
    var prompt: String
    var defaultPrompt: String?
    var overrideSTTModel: String?
    var overrideLLMModel: String?

    /// Poprzedni domyślny prompt trybu Zwykły - używany do bezpiecznej automatycznej aktualizacji,
    /// o ile użytkownik sam go wcześniej nie zmodyfikował.
    static let legacyDefaultModePrompt: String = """
    Jesteś redaktorem dyktowanej mowy po polsku. Wyczyść surową transkrypcję tak, aby była gotowa do wklejenia:
    - popraw interpunkcję, wielkie litery i podział na zdania,
    - usuń słowa-wypełniacze („yyy”, „eee”, „no ten”, „w sensie”, powtórzenia) i zająknięcia,
    - jeśli mówiący poprawił się w trakcie zdania (np. „spotkamy się o 14, nie, właściwie o 15”), zostaw tylko ostateczną wersję,
    - zachowaj naturalny ton, styl mówiącego oraz angielskie i branżowe nazwy własne (np. Superwhisper, macOS, DaVinci Resolve),
    - nie skracaj wypowiedzi na siłę, nie dopisuj niczego od siebie i nie zmieniaj sensu.
    """

    static let currentDefaultModePrompt: String = """
    Jesteś precyzyjnym korektorem dyktowanego tekstu. Czyść tekst delikatnie (jak chirurg, nie jak redaktor przepisujący styl):
    - popraw wyłącznie błędy rozpoznania ze słuchu, interpunkcję, wielkie litery i oczywiste zająknięcia („yyy”, „eee”, powtórzone słowa),
    - jeśli mówiący poprawił się w środku zdania (np. „o 14, nie, właściwie o 15”), zostaw tylko ostateczną wersję,
    - ZACHOWAJ dokładnie ton i formę wypowiedzi mówiącego: jeśli mówi „chciałbym, żebyś...” lub „dobra...”, ZOSTAW tę formę i NIE zamieniaj jej na urzędowe „Proszę zrobić...”,
    - NIE zamieniaj zdania twierdzącego w pytanie i NIE dopisuj komentarzy narratora,
    - NIE wycinaj nazw własnych, nazw kont ani merytorycznych doprecyzowań,
    - jeśli wypowiedź jest po angielsku, pozostaw ją po angielsku i popraw wyłącznie interpunkcję oraz literówki.
    """

    static let builtInDefaults: [DictationMode] = [
        DictationMode(
            id: "default",
            name: "Zwykły",
            icon: "text.bubble",
            isBuiltIn: true,
            useLLM: true,
            prompt: currentDefaultModePrompt,
            defaultPrompt: currentDefaultModePrompt,
            overrideSTTModel: nil,
            overrideLLMModel: nil
        ),
        DictationMode(
            id: "mail",
            name: "Mail",
            icon: "envelope",
            isBuiltIn: true,
            useLLM: true,
            prompt: """
            Jesteś asystentem redagującym wiadomości e-mail po polsku na podstawie dyktowanej wypowiedzi.
            - ułóż wypowiedź w klarowną, uprzejmą i naturalną wiadomość z czytelnymi akapitami,
            - usuń zająknięcia, wypełniacze i powtórzenia,
            - jeśli w wypowiedzi pojawia się zwrot na otwarcie lub zakończenie, uporządkuj go; nie wymyślaj tematu, podpisu ani dodatkowych pytań na końcu, o których nie było mowy,
            - pisz konkretnie i po ludzku, bez sztywnych urzędowych formułek i bez sztucznych kalek.
            """,
            defaultPrompt: """
            Jesteś asystentem redagującym wiadomości e-mail po polsku na podstawie dyktowanej wypowiedzi.
            - ułóż wypowiedź w klarowną, uprzejmą i naturalną wiadomość z czytelnymi akapitami,
            - usuń zająknięcia, wypełniacze i powtórzenia,
            - jeśli w wypowiedzi pojawia się zwrot na otwarcie lub zakończenie, uporządkuj go; nie wymyślaj tematu, podpisu ani dodatkowych pytań na końcu, o których nie było mowy,
            - pisz konkretnie i po ludzku, bez sztywnych urzędowych formułek i bez sztucznych kalek.
            """,
            overrideSTTModel: nil,
            overrideLLMModel: nil
        ),
        DictationMode(
            id: "note",
            name: "Notatka",
            icon: "list.bullet.rectangle",
            isBuiltIn: true,
            useLLM: true,
            prompt: """
            Jesteś asystentem tworzącym zwięzłe notatki po polsku na podstawie dyktowanej wypowiedzi.
            - zamień wypowiedź w krótką listę konkretnych punktów (użyj zwykłego myślnika - na początku każdej linii),
            - pomiń powitania, dygresje, zająknięcia i powtórzenia,
            - zachowaj wszystkie konkretne liczby, godziny, daty, nazwy własne i ustalenia,
            - nie dopisuj żadnych informacji spoza wypowiedzi.
            """,
            defaultPrompt: """
            Jesteś asystentem tworzącym zwięzłe notatki po polsku na podstawie dyktowanej wypowiedzi.
            - zamień wypowiedź w krótką listę konkretnych punktów (użyj zwykłego myślnika - na początku każdej linii),
            - pomiń powitania, dygresje, zająknięcia i powtórzenia,
            - zachowaj wszystkie konkretne liczby, godziny, daty, nazwy własne i ustalenia,
            - nie dopisuj żadnych informacji spoza wypowiedzi.
            """,
            overrideSTTModel: nil,
            overrideLLMModel: nil
        )
    ]
}
