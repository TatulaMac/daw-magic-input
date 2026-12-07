# DAW Magic Input

**Z Apple Magic Trackpadu udělá MIDI ovladač pro váš DAW.** Zdarma a open source.

[English](README.md)

DAW Magic Input je malá aplikace v menu baru macOS. Ťuknete na trackpad pěti prsty a z
trackpadu je nástroj: mřížky not, klaviatury, posuvníky (CC) a XY plochy v jakémkoli
rozložení. Okno ukazuje živou mapu trackpadu, takže vždy vidíte, kde máte prsty.

- **Volné rozložení plochy** – trackpad rozdělíte na zóny různých typů a velikostí (mřížka not,
  klaviatura, posuvník, XY plocha). Šest vestavěných rozložení a vlastní z vestavěného editoru.
- **Síla úhozu podle toho, jak silně ťuknete** (trackpady s Force Touch), křivky Citlivá /
  Normální / Tvrdá nebo pevná síla úhozu.
- **Aftertouch** přitlačením drženého tónu – kanálový nebo polyfonní.
- **MPE** – posun do strany ohýbá výšku jednotlivého tónu, nahoru a dolů posílá CC 74, přitlačení
  posílá tlak.
- **Kalibrace** – minutový průvodce nastaví sílu úhozu a aftertouch na váš trackpad a vaši ruku.
- Během hraní je zablokovaný kurzor, kliky i systémová gesta, takže dotyk je vždy tón a nikdy
  klik v DAW.
- Čeština a angličtina.

## Požadavky

- Mac s Apple Silicon a **macOS 27** nebo novějším.
- **Magic Trackpad** (vyzkoušeno: Magic Trackpad s USB-C, 2024).
- Vestavěné trackpady MacBooků by měly fungovat, ale **zatím nejsou vyzkoušené** – budeme rádi
  za zprávu (viz [Hledáme testery](#hledáme-testery)). MacBook bez Force Touch (např. MacBook Neo)
  hraje pevnou silou úhozu. Magic Mouse je v plánu.
- Jakýkoli DAW nebo aplikace s MIDI vstupem (vyvíjeno s Tracktion Waveform).

## Instalace

1. Stáhněte `DAW-Magic-Input-<verze>.dmg` z
   [Releases](https://github.com/TatulaMac/daw-magic-input/releases) a otevřete ho.
2. Přetáhněte **DAW Magic Input** do složky **Aplikace**.
3. Otevřete aplikaci ze složky Aplikace. Aplikace je zdarma a není podepsaná u Applu, proto ji
   macOS napoprvé odmítne. Pak:
   1. Otevřete **Nastavení systému → Soukromí a zabezpečení**.
   2. Sjeďte dolů a u hlášení o *DAW Magic Input* klikněte na **Přesto otevřít**.
   3. Potvrďte. Od teď se otevírá normálně.
4. Zbytek vysvětlí uvítací okno. Aplikace nemá ikonu v Docku, nachází se v **menu baru** (vpravo
   nahoře) jako ikona ruky. Okno se samo otevře jen poprvé, později ho najdete v menu pod
   **Úvodní průvodce…**. Jeho tlačítko **Začít hrát** spustí hraní stejně jako ťuknutí
   pěti prsty.
5. **Povolte Zpřístupnění:** v uvítacím okně klikněte na *Otevřít nastavení Zpřístupnění…* a v
   **Nastavení systému → Zpřístupnění** zapněte **DAW Magic Input**. Aplikace to potřebuje, aby
   během hraní trackpad nehýbal kurzorem a neklikal. Bez toho se MIDI neposílá.

Aplikace nic neposílá na internet a nesbírá žádná data.

### Aktualizace

Ukončete aplikaci (menu → Ukončit), nahraďte ji ve složce Aplikace novou verzí a otevřete.
Protože aplikace není podepsaná u Applu, macOS bere každou novou verzi jako novou aplikaci:
v **Nastavení systému → Zpřístupnění** znovu zapněte **DAW Magic Input** (pokud tam je stará
položka, nejdřív ji odeberte tlačítkem „–“).

## Nastavení DAW

1. Vytvořte stopu s nástrojem (libovolný syntezátor).
2. Jako MIDI vstup zvolte **DAW Magic Input** (nebo „všechny MIDI vstupy“).
3. **Připravte stopu k nahrávání** nebo zapněte příposlech vstupu – jinak stopa MIDI dostává,
   ale nic neuslyšíte.

## Hraní

- **Ťukněte na trackpad všemi pěti prsty najednou** (krátce, bez pohybu). Objeví se hrací okno;
  zvedněte prsty a hrajte.
- **Esc** hraní ukončí a vrátí kurzor.
- **Control+1 … Control+0** během hraní přepínají prvních deset rozložení.
- Všechna nastavení jsou v menu baru: rozložení, citlivost, aftertouch, MPE, velikost,
  průhlednost a umístění okna, kalibrace, jazyk.

## Rozložení

Vestavěná: Mřížka not, Mřížka not + XY plocha, Klaviatura, Klaviatura + posuvníky, Dvě
klaviatury, Posuvníky.

- **Rozložení → Upravit rozložení…** otevře editor: „+“ přidá zónu, tažením ji posunete,
  úchyty změníte velikost, v inspektoru nastavíte noty, stupnice, MIDI kanály, čísla CC a
  rozsahy. Ukládá se samo; úprava vestavěného rozložení vytvoří vaši kopii.
- **Rozložení → Spravovat rozložení…**: pořadí (určuje zkratky Control+číslo), skrytí,
  duplikace, přejmenování, smazání.
- Rozložení jsou soubory JSON ve složce
  `~/Library/Application Support/DAW Magic Input/Layouts` – snadno je zálohujete a sdílíte.

## Citlivost, aftertouch a MPE

- **Citlivost**: jak se síla ťuknutí převádí na sílu úhozu – Citlivá, Normální, Tvrdá nebo
  Fixní (síla úhozu nastavená v rozložení).
- **Aftertouch**: Vypnuto, Kanálový (většina syntezátorů) nebo Polyfonní. Přitlačte držený tón.
- **MPE**: zapínejte jen pro syntezátor se zapnutým MPE (např. Vital, Massive X). Každý tón má
  vlastní MIDI kanál; posun do strany ohýbá jeho výšku (rozsah ±48 půltónů), nahoru a dolů
  posílá CC 74, přitlačení posílá tlak.

Tyto nabídky se ukazují jen u trackpadů, které snímají sílu stisku.

## Kalibrace

**Kalibrace → Kalibrovat…** vás v hracím okně provede čtyřmi krátkými kroky (jemné ťukání,
položený prst, pevný stisk, silné ťukání; Esc ruší). Aplikace výsledek zkontroluje, uloží a
hned použije. **Kalibrace → Výchozí** vrátí vestavěné hodnoty. Kalibrace je dobrovolná –
Magic Trackpad je už změřený.

## Hledáme testery

**Máte MacBook?** Vyzkoušejte aplikaci na jeho vestavěném trackpadu a napište, jak se hraje.
Ještě lépe: udělejte kalibraci, zvolte **Kalibrace → Zobrazit soubor kalibrace** a soubor
přiložte k [novému issue](https://github.com/TatulaMac/daw-magic-input/issues). Obsahuje jen
model Macu a naměřená čísla (žádné osobní údaje). Zkontrolované výsledky se stanou výchozími
pro daný model MacBooku, takže další majitel už kalibrovat nemusí.

Chyby a nápady také pište jako issue.

## Licence

[MIT](LICENSE) © 2026 TatulaMac. Vyvíjeno s [Claude Code](https://claude.com/claude-code).

Nesouvisí se společností Apple. Magic Trackpad, Magic Mouse a MacBook jsou ochranné známky
společnosti Apple Inc.
