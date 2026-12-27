//! What a button's words mean: which ones send, buy, delete and so on, in the
//! common European languages, whatever the capitals, accents, emoji or spacing.
//!
//! The idea of judging a click by its label comes from Freefall (MIT).

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Kind {
    Send,
    Submit,
    Post,
    Buy,
    Delete,
    Discard,
    Reset,
    Install,
    Grant,
    SignOut,
    Unsubscribe,
    Cancel,
    Block,
    Merge,
    Call,
    Close,
    Power,
    Run,
    /// "Yes" to something risky, or "Confirm" with nothing to go by.
    Confirm,
}

impl Kind {
    /// The question, and the word on the button that says yes.
    pub fn ask(self) -> (&'static str, &'static str) {
        match self {
            Kind::Send => ("Send this message?", "Send"),
            Kind::Submit => ("Submit this?", "Submit"),
            Kind::Post => ("Post this?", "Post"),
            Kind::Buy => ("Go ahead with this order?", "Buy"),
            Kind::Delete => ("Delete this?", "Delete"),
            Kind::Discard => ("Lose what is not saved?", "Discard"),
            Kind::Reset => ("Reset this?", "Reset"),
            Kind::Install => ("Install this?", "Install"),
            Kind::Grant => ("Allow this?", "Allow"),
            Kind::SignOut => ("Sign out?", "Sign out"),
            Kind::Unsubscribe => ("Unsubscribe?", "Unsubscribe"),
            Kind::Cancel => ("Cancel this for good?", "Cancel it"),
            Kind::Block => ("Block this?", "Block"),
            Kind::Merge => ("Make this change?", "Go ahead"),
            Kind::Call => ("Start this call?", "Call"),
            Kind::Close => ("Close this?", "Close"),
            Kind::Power => ("Turn off or restart?", "Go ahead"),
            Kind::Run => ("Run this?", "Run"),
            Kind::Confirm => ("Go on with this?", "Continue"),
        }
    }
    /// Loses work, money or runs something: asked about at every level.
    pub fn grave(self) -> bool {
        matches!(self, Kind::Buy | Kind::Delete | Kind::Discard | Kind::Reset | Kind::Cancel | Kind::Close | Kind::Power | Kind::Run)
    }
}

/// Words that mean it wherever they stand in a short label.
const STRONG: &[(Kind, &str)] = &[
    (Kind::Send, "send resend senden absenden abschicken versenden envoyer enviar envia envie mandar invia inviare verzenden verzend \
        versturen verstuur skicka laheta wyslij odeslat kuldes elkuldes trimite trimiteti gonder отправить отправь надіслати відправити αποστολη পাঠান"),
    (Kind::Submit, "submit einreichen soumettre submeter indienen inviala"),
    (Kind::Post, "publish tweet retweet repost veroffentlichen posten publier publicar pubblica pubblicare publiceren publicera \
        offentliggor publiser julkaise opublikuj publikuj publikovat zverejnit опубликовать yayinla deploy bereitstellen deployer desplegar"),
    (Kind::Buy, "buy pay purchase checkout donate subscribe reorder kaufen bezahlen zahlen bestellen spenden abonnieren buchen uberweisen \
        acheter payer commander reserver comprar pagar reservar acquista acquistare paga pagare ordina prenota kopen betalen \
        afrekenen boeken overmaken kop betala bestall boka kob betal osta maksa kup zaplac zamow koupit zaplatit objednat vasarlas \
        fizetes cumpara plateste купить оплатить заказать придбати αγορα πληρωμη"),
    (Kind::Delete, "delete remove erase uninstall destroy purge wipe loschen loeschen entfernen deinstallieren supprimer effacer \
        desinstaller eliminar borrar quitar desinstalar excluir remover elimina eliminare rimuovi rimuovere disinstalla cancella \
        verwijderen verwijder wissen radera avinstallera slet fjern afinstaller avinstaller slett poista usun odinstaluj smazat \
        odstranit odinstalovat torles eltavolitas sterge stergeti dezinstaleaza sil kaldir удалить удали видалити διαγραφη মুছুন"),
    (Kind::Discard, "discard overwrite verwerfen uberschreiben ecraser descartar sobrescribir sobrescrever scarta sovrascrivi verwerpen \
        overschrijven forkasta kasser odrzuc zahodit"),
    (Kind::Reset, "zurucksetzen reinitialiser restablecer redefinir ripristina herstellen"),
    (Kind::Install, "installieren instalar installa installeren installera installer zainstaluj nainstalovat установить"),
    (Kind::Grant, "grant authorize authorise erlauben zulassen genehmigen autoriser approuver permitir autorizar consenti autorizza \
        toestaan goedkeuren tillat godkann godkend zezwol povolit разрешить"),
    (Kind::SignOut, "logout signout logoff abmelden ausloggen deconnexion deconnecter disconnetti uitloggen afmelden wyloguj odhlasit выйти"),
    (Kind::Unsubscribe, "unsubscribe abbestellen desabonner uitschrijven avprenumerera"),
    (Kind::Block, "blockieren bloquer bloquear blocca blokkeren blockera blokker zablokuj заблокировать"),
    (Kind::Cancel, "revoke deactivate kundigen resilier"),
    (Kind::Call, "anrufen appeler llamar chiama bellen позвонить"),
    (Kind::Close, "quit terminate beenden quitter afsluiten avsluta zakoncz ukoncit"),
    (Kind::Power, "shutdown reboot herunterfahren redemarrer eteindre riavvia spegni reiniciar"),
    (Kind::Run, "execute ausfuhren executer ejecutar executar esegui uitvoeren"),
];

/// Words in a row, anywhere in a short label.
const PHRASES: &[(Kind, &str)] = &[
    (Kind::Submit, "apply now|sign document|sign contract|sign now|sign here|submit application"),
    (Kind::Buy, "check out|place order|place your order|place my order|order now|order and pay|confirm order|complete order|place bid|\
        start free trial|start trial|start membership|send money|send payment|transfer money|transfer funds|satin al|finaliser la commande|\
        realizar pedido|finalizar compra|hacer pedido"),
    (Kind::Delete, "empty bin|empty trash|empty wastebasket|empty recycle bin|empty folder|empty cart|move to bin|move to trash|\
        move to the bin|move to the trash|move to wastebasket|move to recycle bin|clear history|clear data|clear browsing data|clear cart|\
        clear chat|clear conversation|clear storage|clear all data|clear site data|format disk|format drive|format partition|format volume|\
        format usb|format card|format device|format now|papierkorb leeren|vider la corbeille|vaciar papelera|vaciar la papelera|\
        svuota cestino|svuota il cestino|esvaziar lixeira|prullenbak legen|tom papperskorgen|ta bort|in den papierkorb|\
        mettre a la corbeille|mover a la papelera|sposta nel cestino|oproznij kosz|очистить корзину|মুছে ফেলুন"),
    (Kind::Discard, "dont save|do not save|without saving|leave page|leave site|leave anyway|close anyway|exit anyway|nicht speichern|\
        ne pas enregistrer|no guardar|non salvare|nao salvar|niet opslaan|spara inte|gem ikke|ikke lagre|nie zapisuj|neukladat|не сохранять"),
    (Kind::Reset, "factory reset|reset to defaults|restore defaults|restore factory|reset all|reset everything"),
    (Kind::Grant, "give access|always allow|i agree|agree and|accept and|approve and|trust this|full access"),
    (Kind::SignOut, "sign out|log out|log off|sign off|cerrar sesion|terminar sessao|encerrar sessao|se deconnecter|logga ut|log ud|logg ut|\
        kirjaudu ulos|cikis yap"),
    (Kind::Unsubscribe, "darse de baja|se desabonner|annulla iscrizione|cancelar inscricao"),
    (Kind::Cancel, "cancel subscription|cancel order|cancel booking|cancel reservation|cancel membership|cancel plan|cancel appointment|\
        cancel meeting|cancel event|cancel account|close account|deactivate account|leave group|leave server|leave channel|leave team|\
        leave organization|leave organisation|leave conversation|cancel my subscription|cancel my order"),
    (Kind::Merge, "merge pull request|confirm merge|squash and merge|rebase and merge|merge branch|merge when|enable auto merge|\
        force push|push origin|push changes|push commits|push to"),
    (Kind::Call, "start call|voice call|video call|call now|start video call"),
    (Kind::Close, "force quit|end task|end process|kill process|close window|close all|close tab|close tabs|close other tabs|close app|\
        fenster schliessen|fermer la fenetre|cerrar ventana|chiudi finestra"),
    (Kind::Power, "shut down|power off|turn off computer|restart now|restart computer|restart and update|neu starten"),
    (Kind::Run, "run anyway|run command|run script|run workflow|run now|run program|run in terminal|open anyway"),
];

/// Words that are as often a noun or a harmless thing: only on their own, or
/// first and followed by one of these.
const WEAK: &[(Kind, &str, &str)] = &[
    (Kind::Post, "post", "now comment reply all tweet to update it this and anonymously"),
    (Kind::Buy, "order", "and it this online with"),
    (Kind::Buy, "book", "now a an it this the your my with online and flight flights table ticket tickets room seat trip hotel stay \
        appointment ride car for"),
    (Kind::Buy, "bid", "now"),
    (Kind::Buy, "transfer", "now money funds to all it this and ownership"),
    (Kind::Delete, "trash", "it this message conversation file files"),
    (Kind::Delete, "bin", "it this"),
    (Kind::Reset, "reset", "to settings password device pc computer app browser now and this my network keys api token profile permissions"),
    (Kind::Install, "install", "now app update updates and it this extension anyway plugin package theme all for on from to"),
    (Kind::Grant, "allow", "all access once always this for while and notifications camera microphone location only remote screen in"),
    (Kind::Grant, "approve", "request this and all pull changes pr access it now transaction payment"),
    (Kind::Grant, "accept", "invite invitation request call offer terms and the this it risk order all changes"),
    (Kind::Grant, "akzeptieren", "und"),
    (Kind::Grant, "accepter", "et"),
    (Kind::Grant, "aceptar", "y"),
    (Kind::Grant, "agree", "and to"),
    (Kind::Grant, "trust", "this and device computer app"),
    (Kind::Block, "block", "user contact sender account this and number person caller website site them him her"),
    (Kind::Merge, "merge", "now this and anyway into it"),
    (Kind::Merge, "push", "to now"),
    (Kind::Call, "call", "now again back anyway"),
    (Kind::Close, "exit", "app application now without program game"),
    (Kind::Close, "kill", "it all process"),
    (Kind::Power, "restart", "now computer system device pc and"),
    (Kind::Run, "run", "all file query it this now again code job pipeline as"),
    (Kind::Submit, "sign", "now and it"),
    (Kind::Confirm, "confirm", "and it this changes now transaction transfer payment booking purchase delete deletion"),
    (Kind::Confirm, "bestatigen", "und"),
    (Kind::Confirm, "confirmer", "et la le"),
    (Kind::Confirm, "confirmar", "y e"),
    (Kind::Confirm, "conferma", "e"),
];

/// Sends what was written, or only opens a place to write: it depends on
/// whether something was written.
const COMPOSER: &[&str] = &[
    "reply", "comment", "share", "invite", "antworten", "kommentieren", "teilen", "repondre", "commenter", "partager", "responder",
    "comentar", "compartir", "compartilhar", "rispondi", "commenta", "condividi", "beantwoorden", "delen", "svara", "kommentera", "dela",
    "svar", "odpowiedz", "ответить",
];

/// A label that starts like this only shows, undoes or refuses something.
const HARMLESS: &[&str] = &[
    "show", "view", "see", "open", "sort", "filter", "hide", "cancel", "abort", "undo", "dont", "do", "no", "not", "never", "keep", "search",
    "find", "learn", "how", "about", "edit", "copy", "select", "read", "back", "list", "manage", "recent", "recently", "preview",
    "print", "download", "why", "what", "when", "where", "who", "track", "schedule", "last", "next", "previous", "all", "save", "enable", "go",
    "anzeigen", "abbrechen", "zuruck", "nein", "nicht", "voir", "afficher", "annuler", "non", "ne", "ver", "mostrar", "cancelar",
    "deshacer", "desfazer", "annulla", "mostra", "annuleren", "toon", "visa", "avbryt", "annuller", "anuluj", "zrusit", "отмена",
];
/// After one of these a label goes on with a second action.
const AND: &[&str] = &["and", "then", "und", "et", "y", "e", "en", "och", "og", "ja", "i", "a", "и"];

/// What taking away harms no one: "Remove filter".
const TRIFLES: &[&str] = &[
    "filter", "filters", "formatting", "format", "highlight", "highlights", "sort", "sorting", "search", "selection", "spacing", "zoom",
    "indent", "background", "filtro", "filtros", "filtre", "filtres", "filtri", "formatierung", "hervorhebung", "markierung", "suche",
    "layout", "view", "column", "grouping", "bookmark", "favorites", "favourites", "favorite", "favourite", "like", "reaction", "star",
];
const TAKES_AWAY: &[&str] = &[
    "remove", "delete", "reset", "entfernen", "loschen", "zurucksetzen", "supprimer", "effacer", "reinitialiser", "quitar", "eliminar",
    "borrar", "restablecer", "remover", "rimuovi", "elimina", "ripristina", "verwijderen", "wissen", "fjern", "usun",
];

/// "Send" that moves things on a drawing, and other fixed names.
const INNOCENT: &[&str] = &[
    "send to back", "send backward", "send backwards", "send to front", "post office", "checkout branch", "block quote", "merge cells",
    "accept cookies", "accept all cookies", "allow cookies", "allow all cookies", "accept all", "alle akzeptieren", "tout accepter",
    "aceptar todo", "aceptar todas", "accetta tutti", "alles accepteren", "exit full screen", "exit fullscreen", "exit reader view",
    "run time", "call history", "delete key", "pay attention", "remove from selection", "send tab to device", "save and exit",
];

/// Yes, in a dialog: it means whatever the dialog says.
const YES: &[&str] = &[
    "yes", "ok", "okay", "continue", "confirm", "proceed", "sure", "apply", "accept", "next", "done", "agree", "go ahead", "im sure", "i understand",
    "yes continue", "got it", "ja", "weiter", "fortfahren", "bestatigen", "oui", "continuer", "confirmer", "accepter", "valider", "si", "continuar",
    "confirmar", "aceptar", "sim", "aceitar", "conferma", "continua", "accetta", "doorgaan", "bevestigen", "fortsatt", "fortsaet", "bekrafta",
    "tak", "kontynuuj", "potwierdz", "ano", "pokracovat", "igen", "da", "evet", "tamam", "да", "продолжить", "ναι", "হ্যাঁ", "ঠিক আছে", "submit",
];

/// What makes a dialog risky, beside the words above.
const DIALOG: &[(Kind, &str)] = &[
    (Kind::Delete, "will be deleted|be removed|permanently|cannot be undone|cant be undone|can not be undone|be erased|will be lost|\
        endgultig|unwiderruflich|definitivement|irreversible|permanentemente|definitivamente|definitief|geloscht|supprime|eliminado|eliminato"),
    (Kind::Discard, "unsaved|not saved|lose your changes|lose changes|nicht gespeichert|non enregistre|sin guardar|non salvate|niet opgeslagen"),
    (Kind::Send, "send this|send anyway|send without|send message|send it|be sent|send to all"),
    (Kind::Buy, "you will be charged|be charged|payment|your order|purchase|total"),
    (Kind::Power, "restart|shut down|power off"),
    (Kind::Grant, "wants to access|wants access|wants to|allow this|allow access|be able to|permission"),
    (Kind::Install, "will be installed|install"),
    (Kind::Post, "be published|be public"),
    (Kind::Cancel, "cancel your|your subscription"),
    (Kind::Block, "block"),
    (Kind::Reset, "reset"),
    (Kind::Close, "close all|still running"),
];

/// One letter as its plain Latin form where it has one.
fn plain(c: char, out: &mut String) {
    let n = c as u32;
    let basic = |from: u32, first: u8| out_char(first + ((n - from) % 26) as u8);
    fn out_char(b: u8) -> char {
        b as char
    }
    let c = match n {
        0xff01..=0xff5e => char::from_u32(n - 0xfee0).unwrap_or(c),
        // Mathematical letters: 26 capitals, then 26 small ones, in each style.
        0x1d400..=0x1d6a3 => basic(0x1d400, b'a'),
        0x1d7ce..=0x1d7ff => (b'0' + ((n - 0x1d7ce) % 10) as u8) as char,
        0x24b6..=0x24cf => basic(0x24b6, b'a'),
        0x24d0..=0x24e9 => basic(0x24d0, b'a'),
        0x1f130..=0x1f149 => basic(0x1f130, b'a'),
        0x1f150..=0x1f169 => basic(0x1f150, b'a'),
        0x1f170..=0x1f189 => basic(0x1f170, b'a'),
        _ => c,
    };
    for l in c.to_lowercase() {
        let simple = match l {
            '\u{300}'..='\u{36f}' => continue,
            'à'..='å' | 'ā' | 'ă' | 'ą' | 'ǎ' => 'a',
            'ç' | 'ć' | 'č' | 'ĉ' | 'ċ' => 'c',
            'ď' | 'đ' | 'ð' => 'd',
            'è'..='ë' | 'ē' | 'ĕ' | 'ė' | 'ę' | 'ě' => 'e',
            'ğ' | 'ģ' | 'ĝ' => 'g',
            'ì'..='ï' | 'ī' | 'į' | 'ı' => 'i',
            'ķ' => 'k',
            'ł' | 'ľ' | 'ļ' | 'ĺ' => 'l',
            'ñ' | 'ń' | 'ň' | 'ņ' => 'n',
            'ò'..='ö' | 'ø' | 'ō' | 'ő' => 'o',
            'ř' | 'ŕ' => 'r',
            'ś' | 'š' | 'ş' | 'ș' => 's',
            'ť' | 'ţ' | 'ț' => 't',
            'ù'..='ü' | 'ū' | 'ů' | 'ű' | 'ų' => 'u',
            'ý' | 'ÿ' => 'y',
            'ź' | 'ż' | 'ž' => 'z',
            'ß' => {
                out.push_str("ss");
                continue;
            }
            'æ' => {
                out.push_str("ae");
                continue;
            }
            'œ' => {
                out.push_str("oe");
                continue;
            }
            'ά' => 'α',
            'έ' => 'ε',
            'ή' => 'η',
            'ί' => 'ι',
            'ό' => 'ο',
            'ύ' => 'υ',
            'ώ' => 'ω',
            'ς' => 'σ',
            l => l,
        };
        out.push(simple);
    }
}

fn invisible(c: char) -> bool {
    matches!(c as u32, 0xad | 0x34f | 0x61c | 0x180e | 0x200b..=0x200f | 0x202a..=0x202e | 0x2060..=0x206f | 0xfe00..=0xfe0f | 0xfeff | 0xe0000..=0xe007f)
}

/// Letters of other alphabets that look Latin, as Latin.
fn latin(word: &str) -> String {
    word.chars()
        .map(|c| match c {
            'а' | 'α' => 'a',
            'ь' | 'в' => 'b',
            'с' | 'ϲ' => 'c',
            'ԁ' => 'd',
            'е' | 'ε' => 'e',
            'һ' => 'h',
            'і' | 'ι' => 'i',
            'ј' => 'j',
            'к' | 'κ' => 'k',
            'ӏ' => 'l',
            'м' => 'm',
            'н' => 'h',
            'о' | 'ο' => 'o',
            'р' | 'ρ' => 'p',
            'ѕ' => 's',
            'т' | 'τ' => 't',
            'υ' | 'ս' => 'u',
            'ν' => 'v',
            'х' | 'χ' => 'x',
            'у' => 'y',
            'п' | 'η' => 'n',
            c => c,
        })
        .collect()
}

/// The words of a label, in lower case and without accents.
pub(crate) fn words(text: &str) -> Vec<String> {
    let mut flat = String::with_capacity(text.len());
    let mut small = false;
    for c in text.chars().filter(|c| !invisible(*c)) {
        if matches!(c, '\'' | '’' | '‘' | '´' | '`') {
            continue; // "don't" is one word
        }
        // sendMessage
        if small && c.is_ascii_uppercase() {
            flat.push(' ');
        }
        small = c.is_ascii_lowercase();
        plain(c, &mut flat);
    }
    let mut out: Vec<String> = vec![];
    let mut letters = String::new();
    let end = |letters: &mut String, out: &mut Vec<String>| {
        // "S E N D"
        if letters.chars().count() >= 3 {
            out.push(std::mem::take(letters));
        } else {
            out.extend(letters.drain(..).map(String::from));
        }
    };
    for word in flat.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()) {
        if word.chars().count() == 1 && !word.starts_with(|c: char| c.is_numeric()) {
            letters.push_str(word);
        } else {
            end(&mut letters, &mut out);
            out.push(word.to_string());
        }
    }
    end(&mut letters, &mut out);
    out
}

/// The label without a shortcut at its end: "Delete  Del", "Send (Ctrl+Enter)".
fn without_keys(label: &str) -> &str {
    let label = label.trim();
    if label.ends_with(')')
        && let Some(open) = label.rfind('(')
        && open > 0
    {
        return label[..open].trim();
    }
    match label.split_once('\t') {
        Some((name, _)) => name.trim(),
        None => label,
    }
}

fn has(list: &str, word: &str) -> bool {
    list.split_ascii_whitespace().any(|w| w == word)
}

/// Where `phrase` stands in `words`.
fn find(words: &[String], phrase: &str) -> Option<usize> {
    let parts: Vec<&str> = phrase.split_whitespace().collect();
    words.windows(parts.len()).position(|w| w.iter().zip(&parts).all(|(a, b)| a == b))
}

fn strong(word: &str) -> Option<Kind> {
    let kind = |w: &str| STRONG.iter().find(|s| has(s.1, w)).map(|s| s.0);
    kind(word).or_else(|| if word.is_ascii() { None } else { kind(&latin(word)) })
}

fn phrase(words: &[String]) -> Option<(Kind, usize)> {
    PHRASES.iter().find_map(|(kind, all)| all.split('|').find_map(|p| find(words, p.trim())).map(|at| (*kind, at)))
}

/// What pressing something with this label does, if that is risky.
/// `loose`: a row, a heading, a text: rarely a button, so it must be one by its words.
pub(crate) fn risk(label: &str, loose: bool, wrote: bool) -> Option<Kind> {
    let label = without_keys(label);
    // A second reading joins words cut by a mark or an emoji: "Se🔥nd".
    let joined: String = label.chars().filter(|c| c.is_alphanumeric() || c.is_whitespace()).collect();
    let first = words(label);
    let kind = read(&first, loose, wrote);
    if kind.is_some() || joined.chars().count() == label.chars().count() {
        return kind;
    }
    let second = words(&joined);
    if second == first { None } else { read(&second, loose, wrote).filter(|_| second.len() < first.len()) }
}

fn read(words: &[String], loose: bool, wrote: bool) -> Option<Kind> {
    let first = words.first()?;
    let count = words.len();
    if INNOCENT.iter().any(|p| find(words, p) == Some(0)) {
        return None;
    }
    if loose && count > 3 {
        return None;
    }
    let trifle = |from: usize| words[from..].iter().any(|w| TRIFLES.contains(&w.as_str()));
    let found_phrase = phrase(words);
    if let Some((kind, at)) = found_phrase
        && (at == 0 || !loose)
        && (count <= 8 || at == 0)
        // "How to sign out", "View place order help"; but "Don't save" is itself a phrase.
        && (at == 0 || !HARMLESS.contains(&first.as_str()) || words[..at].iter().any(|w| AND.contains(&w.as_str())))
    {
        return Some(kind);
    }
    if HARMLESS.contains(&first.as_str()) {
        // "Save and send", "Download and install"
        let and = words.iter().position(|w| AND.contains(&w.as_str())).filter(|i| *i > 0 && *i + 1 < count)?;
        return read(&words[and + 1..], loose, wrote);
    }
    if let Some((at, kind)) = words.iter().enumerate().find_map(|(i, w)| strong(w).map(|k| (i, k)))
        && (at == 0 || (!loose && count <= 6))
    {
        if TAKES_AWAY.contains(&words[at].as_str()) && (trifle(at) || (at > 0 && trifle(0))) {
            return None;
        }
        return Some(kind);
    }
    let latin_first = latin(first);
    if let Some((kind, _, after)) = WEAK.iter().find(|w| w.1 == first || w.1 == latin_first)
        && words.get(1).is_none_or(|next| has(after, next) || AND.contains(&next.as_str()))
        && !words.iter().any(|w| w.starts_with("cookie"))
    {
        return Some(*kind);
    }
    if wrote && !loose && COMPOSER.contains(&first.as_str()) && count <= 3 {
        return Some(Kind::Send);
    }
    // "Yes, delete it" and "Order & pay" were found above; "Now, order".
    None
}

/// What "Yes" in a dialog with this text agrees to.
pub(crate) fn dialog(text: &str) -> Option<Kind> {
    let words = words(text);
    let words = &words[..words.len().min(120)];
    if words.iter().any(|w| w.starts_with("cookie")) {
        return None;
    }
    let by_word = words.iter().find_map(|w| strong(w).filter(|k| !matches!(k, Kind::Send | Kind::Call | Kind::Submit)));
    by_word
        .or_else(|| phrase(words).map(|p| p.0))
        .or_else(|| DIALOG.iter().find(|d| d.1.split('|').any(|p| find(words, p.trim()).is_some())).map(|d| d.0))
}

pub(crate) fn yes(label: &str) -> bool {
    let w = words(without_keys(label)).join(" ");
    YES.iter().any(|y| words(y).join(" ") == w)
}

fn any(text: &str, list: &str) -> bool {
    words(text).iter().any(|w| has(list, w))
}

/// A field one writes a message in, by its name or hint.
pub(crate) fn composer(text: &str) -> bool {
    any(text, "message messages nachricht nachrichten mensaje messaggio mensagem bericht meddelande besked melding viesti wiadomosc zprava \
        uzenet mesaj сообщение повідомлення reply antwort antworten repondre reponse respuesta responder rispondi antwoord svar comment \
        comments kommentar commentaire comentario commento reactie chat post tweet compose dm happening মেসেজ বার্তা")
}
/// A search box or an address bar: Enter only looks something up.
pub(crate) fn search(text: &str) -> bool {
    any(text, "search find filter address url location lookup query jump suche suchen adresse rechercher recherche buscar busca cerca \
        zoeken sok soka szukaj hledat kereses cauta ara поиск найти пошук αναζητηση অনুসন্ধান")
}
/// A field about paying.
pub(crate) fn payment(text: &str) -> bool {
    any(text, "card cvv cvc iban amount expiry karte kartennummer carte tarjeta carta kaart betrag montant importe")
}
pub(crate) fn bin(text: &str) -> bool {
    any(text, "trash bin wastebasket papierkorb corbeille papelera lixeira cestino prullenbak papperskorg papperskorgen papirkurv \
        roskakori kosz kos koszyk lomtar cop корзина кошик")
}
