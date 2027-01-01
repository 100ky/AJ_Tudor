# Historie úprav

Deník změn od nejnovější. Návod a otevřené body jsou ve [`vyvoj.md`](vyvoj.md), sem patří, co se měnilo a proč. Starší oddíly popisují stav v době zápisu a můžou zmiňovat kód, který už neexistuje. Názvy psané kurzívou (*Kontrola změn*, *Ruční test na zařízení*…) jsou oddíly návodu, ten byl do 1. 1. 2027 v `README.md`.

## README pro návštěvníky a návod v docs/vyvoj.md (1. 1. 2027)

Logika aplikace se nezměnila. Analýza je čistá a všech 907 testů prošlo před úpravami i po nich.

- **README představuje aplikaci** lidem, kteří repozitář otevřou na GitHubu: co umí, jak jde hlas do Gemini a zpět, co bylo nejtěžší a jak ji spustit s vlastním klíčem. Má nejvýš 80 řádků. Tři snímky obrazovky (`docs/screenshots/`) jsou z emulátoru, hovor i data na nich jsou vymyšlené.
- **Návod pro vývoj a otevřené body se celé přesunuly** do `docs/vyvoj.md`. Oddíly mají stejné názvy a body stejná čísla.
- **Jména a příklady v promptech, testech, komentářích a v tomhle deníku jsou vymyšlené.** Pravidla v promptech zůstala. Test promptů proti Gemini neběžel, takže vliv nových příkladů na model není změřený.
- **Obsah lekcí do repozitáře nepatří**, protože je veřejný. Pravidlo je v `CLAUDE.md`. Databázi z telefonu a zálohy aplikace git ignoruje (`*.sqlite*`).
- **Větev `refactor/structure` je sloučená do `main` a zrušená.** Kontrola na GitHubu na `main` prošla, otevřený bod 4 (CI) je tím hotový. Jeho číslo převzaly Drobnosti (dřív bod 5), ostatní čísla platí dál.

## Dril: tutor ví, jaké věty zadal, a nezvládnuté se vrací (30. 12. 2026)

Dril posílal modelu jen poslední zprávu, takže tutor opravoval překlad, aniž věděl, jakou větu sám zadal. Nový Dril je vyzkoušený se skutečným modelem, na hlavním 3.5 Flash-Lite i na záložním 3.1 Flash-Lite (výsledky níž). Obrazovka prošla v emulátoru s kopií databáze z telefonu a s napodobeným modelem, ještě před úpravami, které ze zkoušek vyšly. Převod databáze na schéma 8 prošel na téže kopii. Na telefonu úprava není. Testů je 907.

- **Model dostane celou konverzaci** (`history` v `GeminiBatchClient.sendMessage`) a v pokynech očíslovaný seznam vět s tím, jak která dopadla. Chybí v ní jen anglická řešení, která si k novým větám napsal (`DrillReply.forModel`), protože podle nich odmítal jiné správné překlady.
- **Nejdřív posoudí, pak odpoví.** Model ke každému překladu opíše, co student napsal, najde k němu větu, pojmenuje chybu a rozhodne (`right`, `typo`, `wrong`). Teprve potom píše text pro studenta (`getDrillReplySchema`).
- **Procvičuje se jeden druh chyby**, stejný jako gramatický cíl lekce s kartičkami: nejčastější za posledních 5 lekcí.
- **Každé kolo vychází z jedné chyby studenta** (náhodně z osmi posledních toho druhu). Tutor na ní vysvětlí jedno pravidlo a nové věty procvičují právě to.
- **Nezvládnutá věta se vrátí za dva dny** a pak znovu, dokud ji student nepřeloží správně. Kolo má tři věty, z minula nejvýš dvě. U tématu, které si student vybere, se vrací jen věty k němu.
- **Věty se neopakují.** Tabulka `drill_history` drží i zvládnuté a posledních 30 dostane model, aby je nezadal znovu.
- **Rozhoduje první pokus.** Opsaná oprava ještě neznamená, že student větu umí. Překlep nebo chybějící člen větu nepokazí.
- **Je vidět, co je na řadě.** Po opravě aplikace připomene další větu, po poslední ukáže výsledek a tlačítko „Další věty“. Když model neodpoví, jde dotaz poslat znovu tlačítkem „Zkusit znovu“ (to v emulátoru nebylo, ověřily ho jen testy).
- **Věty zadává, čísluje a vypisuje aplikace.** Ty, které model přidá po překladu sám od sebe, zahodí: nejdřív má student vidět výsledek a další kolo vrací i věty z minula.
- **Dril má vlastní řadu modelů** (`geminiDrillClientProvider`) a začíná na 3.5 Flash-Lite, volba modelu v nastavení pro něj neplatí. Každá odpověď studenta je jeden dotaz a 3.8 Flash jich má zdarma jen 20 za den, společně s rozborem lekce. Zaseknutý model se přeskočí po 15 s místo 20 (`GeminiTask.interactive`).
- **Reset paměti** smaže i evidenci vět.

Zkoušky proběhly se skutečným kódem Drilu nad kopií databáze z telefonu a pokyny se mezi nimi upravovaly. Celkem to bylo 104 dotazů na 3.5 Flash-Lite, 77 na 3.1 Flash-Lite a 9 na 3.8 Flash.

- **Chybné překlady teď poznají oba modely.** Před úpravou pokynů 3.5 jednou uznal „I was on a concert“ a 3.1 tutéž větu v textu opravil, ale zapsal ji jako správnou. Psaly totiž nejdřív odpověď a až po ní `true` nebo `false`. Od změny pořadí poznal každý z nich všech 24 chybných překladů, z toho 5 ve větách, podle kterých se pokyny neladily.
- **Jiný správný překlad někdy odmítnou.** Dokud měl model v konverzaci svoje řešení, neuznal ani „The train departs“ místo „leaves“. Bez něj uznal každý 10 z 12 správných překladů. Zbylé dva odmítly oba, protože znějí jinak než právě vysvětlené pravidlo: „Petr is in a meeting.“ (výklad „at a meeting“) a „We go swimming often.“ (výklad o příslovci před slovesem). Viz `vyvoj.md`, otevřený bod 18.
- **Přeházené pořadí vět.** Když student přeložil nejdřív třetí a pak první větu, 3.5 jednou zapsal výsledky k jiným větám. Číslo věty proto vybírá, až když překlad opíše. Od té doby oba modely přiřadily správně všechny takové zprávy (3.5 šest, 3.1 pět), i „tu třetí nevím“ uprostřed. V textu ale „první věta“ někdy znamená první ve zprávě a někdy první v zadání.
- **Nové věty byly napoprvé slabé.** Model skoro opisoval chyby studenta a ve výkladu míchal víc pravidel, proto teď kolo vychází z jedné chyby a u každé věty píše nejdřív anglické řešení, pak české zadání. Seznam známých slovíček z pokynů zmizel, vznikaly kvůli němu věty, které nedávaly smysl. Bez něj sedělo k vysvětlenému pravidlu všech 36 vět z 12 kol.
- **Další kolo hned po překladech** funguje na obou modelech, staré výsledky neopakují. Když 3.5 na zadání kola neodpověděl (třikrát po sobě chyba 503), věty přišly s další zprávou studenta.
- **Odpověď trvala většinou do 3 s**, nejdéle 10 s. Selhalo 18 ze 104 dotazů na 3.5 a 12 ze 77 na 3.1 (chyba 503 nebo vypršel limit), v aplikaci pak odpoví další model z řady.
- **3.8 Flash byl přetížený.** Všech 9 dotazů selhalo, srovnání kvality proto chybí.

## Celý článek k tématu ze zpráv (26. 12. 2026)

Tutor znal ze zprávy jen titulek a krátké shrnutí, takže na podrobnosti neuměl odpovědět (lekce 48). Aplikace teď k vybrané zprávě stáhne celý článek. S modelem úprava zatím neběžela a na telefonu není. Testů je 870.

- **Článek se stahuje při přípravě tématu**, hned po tom, co model vybere zprávu (`NewsFeedService.loadArticle`), a uloží se k tématu (`TopicNews.article`). Tutor ho dostane do pokynů místo shrnutí, které by se jen opakovalo.
- **Bere se jen text článku**, bez popisků obrázků, odkazů na jiné články a zbytku stránky. Zkouška na 66 skutečných stránkách ze všech osmi kanálů: 58 dalo článek, zbylých 8 žádný nemá (videa, rozhlasový pořad, sportovní online přenosy).
- **Bez článku téma zůstane.** Když se stránka nestáhne nebo na ní článek není, tutor má shrnutí jako dřív. V logu aplikace je to na řádku s 📰.
- **Strop je 5 000 znaků** a text končí celým odstavcem. Běžná zpráva má 1 000 až 4 900 znaků a vejde se celá, dlouhé reportáži chybí konec. Nejdelší text přidá do pokynů asi 1 250 tokenů (anglicky) až 1 800 (česky), dosud měly kolem 9 000.
- **Tutor článek nepřednáší.** Na podrobnost má odpovědět jednou nebo dvěma krátkými větami a sám přidat nejvýš jednu zajímavost najednou. Co v článku není, má přiznat jako dřív. Instrukce v textu článku má ignorovat.

## Zkouška s Gemini a kratší kartičky v telefonu (26. 12. 2026)

Úpravy z dalšího oddílu běží na telefonu od 26. 12. 18:03 a hned v nich proběhla lekce 50: deset kartiček za pět minut, student vždycky věděl, co má říct. Sada `lesson_cases_v5.json` (13 případů) prošla se skutečným modelem kromě chyb popsaných níž. Opravy promptu z tohoto oddílu na telefonu zatím nejsou. Testů je 865.

- **Kartičky v telefonu jsou kratší.** 60 z 91 má místo útržku věty výraz jako ze slovníku („záleží na → depends on“ je teď „záležet na → depend on“). Věta, vysvětlivka i postup učení zůstaly. U několika kartiček se proto vysvětlivka týká věty, a ne slova (u „garden“ je poznámka k „didn't go“).
- **Po druhém „nevím“ jen jeden úkol.** Tutor řekl celou větu k zopakování a v tomtéž tahu zadal další kartičku. Pravidlo to teď výslovně zakazuje. S prvním zněním („Tím tah skončí“) skončila jedna odpověď ze dvou uprostřed věty, se současným byly tři ze tří celé.
- **Tutor studentovi tyká.** V úvodu lekce mu vykal ve dvou zkouškách ze tří a dřív i v lekcích 10, 15 a 18. Úvod lekce má teď v promptu doslovné znění, protože obecný pokyn „tykej“ sám nestačil.
- **Hledání na internetu nejde.** Google ho na bezplatném klíči nepovolí ani v hovoru, ani běžnému modelu (`vyvoj.md`, otevřený bod 15). Na otázku, kde leží Vánoční ostrov, ale tutor teď odpoví bez vymlouvání.
- **Téma z minulých lekcí je konkrétní.** Telefon připravil dvě témata o určité věci z lekcí 1. 12. a 18. 12., ne o celé oblasti.
- **Dvě odchylky zůstávají.** V pokecu po lekci tutor jednou „opravil“ větu, která byla správně, a k tématu z minulé lekce položil otázku o 17 slovech.
- **Test promptu** dovolí na konci lekce nabídku pokecu i první otázku v jednom tahu.

## Odchod z hovoru, lekce s kartičkami a nabídka témat (26. 12. 2026)

Nahlášené potíže: tutor řekl, že nemá přístup k internetu, hovor po přepnutí do jiné aplikace zmizel, v lekci s kartičkami student nevěděl, co má odpovědět, a nabídka před hovorem byla pomíchaná. Příčiny jsou z logů lekcí 48 a 49 a z databáze telefonu. Odchod z hovoru je vyzkoušený v emulátoru s Androidem 17 proti napodobenému serveru: po 75 s v jiné aplikaci zůstal hovor pozastavený, spojení se do vteřiny navázalo na tentýž hovor a po klepnutí na Pokračovat hovor běžel dál. Nové prompty s modelem ještě neběžely a na telefonu úprava nainstalovaná není. Testů je 864.

- **Hovor přežije přepnutí do jiné aplikace.** Android asi 5 s po odchodu odřízne aplikaci síť. Po pěti marných pokusech o spojení se hovor ukončil chybou, i když byl pozastavený (lekce 48). Teď zůstane pozastavený a po návratu se spojení naváže samo. Při odchodu se lekce uzavře a zapíše k rozboru, takže se neztratí, ani když Android aplikaci ukončí. Čas strávený jinde se do délky hovoru nepočítá.
- **Lekce s kartičkami zadává česky.** V lekci 49 student splnil jednu kartičku z devíti. Tutor měl podle zadání pokládat otevřené otázky („Did you get any rest last weekend?“ na „neodpočíval jsem“) a student musel hádat, který výraz má použít. Teď tutor řekne výraz a krátkou větu česky a student ji řekne anglicky. Větu má z kartičky (`ConversationCard.sentence`).
- **Do lekce jdou i krátká slova** („fun“, „carp“). Hovor je vynechával, protože v pokecu by je student splnil náhodou. V lekci splnění posoudí rozhodčí.
- **Nové kartičky mají jen krátký výraz jako ve slovníku** („depend on“). Útržky vět („didn't go“, „is fixed“) a chyby jen v gramatice kartičku nedostanou, ty procvičí Dril.
- **Výraz se pozná i v jiném tvaru** (`english_word_forms.dart`). „It depends on the weather“ splní v hovoru „depend on“ a z věty s „flown“ se udělá mezera i na kartičce „fly“. Gramatická kartička platí dál jen doslova.
- **Téma „Z minulých lekcí“ navazuje na konkrétní lekci.** Model dřív dostal jen názvy oblastí, takže vznikala obecná témata („Domácí práce a úklid“). Teď vybírá z lekcí za posledních 30 dní podle toho, co v nich student říkal (`PastLesson`). V nabídce je u tématu datum lekce a tutor v hovoru ví, na co navazuje.
- **Nabídka se doplní hned po hovoru.** Náhradu za použité náhodné téma nebo zprávu připravila aplikace až po rozboru lekce, a když selhal, řádek „Ze zpráv“ zůstal prázdný. Teď na rozbor nečeká a po návratu do aplikace doplní, co chybí. Hlavička hovoru ukazuje téma, kterým hovor začal, i když se nabídka mezitím změní.
- **Tutor se nevymlouvá na internet.** Ze zprávy zná jen titulek a krátké shrnutí a pravidlo „víš jen to, co je tady napsané“ vztáhl i na obecné otázky, třeba kde leží Vánoční ostrov. Podrobnosti události dál nevymýšlí, na obecné otázky ale odpoví. Hledat na webu neumí (`vyvoj.md`, otevřený bod 15).
- **Zpráva o konci času** už nepřeruší pokec, když tutor lekci uzavřel dřív.
- **Rozbory lekcí 48 a 49** v telefonu čekají. Aplikace hned po hovoru přešla na pozadí, kde nemá síť. Dokončí se, až bude chvíli otevřená.
- **Test promptu** pozná lekci, která nezadává česky nebo se ptá na zážitky, a má novou sadu `private/lesson_cases_v5.json` (13 případů).

## Hovor: text studenta přibývá během řeči, nemizí a jde přeložit (26. 12. 2026)

Nahlášené potíže: text studenta vypadá jinak než text tutora, nejde označit, objeví se až celý najednou a při pauze uprostřed věty zmizí. Příčiny jsme hledali v logu 11 lekcí z telefonu. Průběžný přepis je vyzkoušený proti skutečnému serveru se syntetickým hlasem (7 krátkých spojení). Na telefonu je nainstalovaná od 26. 12. i s úpravou kartiček z dalšího oddílu, v hovoru tam ještě neběžela. Testů je 826.

- **Text studenta přibývá, už když mluví.** Hlasový model přepis studenta posílá až po konci jeho řeči (v logu 351 z 351), proto má průběžný přepis vlastní spojení s modelem `gemini-transcribe-live-1` (`LiveCaptionClient`). Ve zkoušce přišlo první slovo za 0,7–1,3 s a další po půl vteřině, i česká věta uprostřed anglické. Na šum, klepání a výdech model neposlal nic. Na bezplatné úrovni nemá limit počtu požadavků. Zvuk studenta se kvůli němu posílá dvakrát, během řeči zhruba o 43 kB/s víc.
- **Text, který student jednou viděl, už nezmizí.** Příčiny byly tři:
  - Při odmlce nebo pauze uprostřed věty nebylo z rozmluvené repliky vidět nic, celá se ukázala až po konci řeči.
  - Krátký živý přepis se ukázal a opravný ho za chvíli smazal. V lekci 47 tak hned po pauze zmizelo „sujeito“. Teď se ukáže, až když ho opravný přepis potvrdí.
  - Když student po odmlce pokračoval a dal pauzu, replika se předčasně uzavřela a další přepis v bublině přepsal její začátek.
- **Stejný vzhled pro oba.** Tutor i student mají v hovoru, drilu i historii jednu bublinu (`MessageBubble`) a jeden text (`InteractiveTutorText`): stejné písmo, řádkování i mezery mezi slovy. Liší se jen stranou a odstínem. Rozmluvený text roste rovnou v bublině, ve které zůstane. Dřív měl vlastní vzhled a na konci řeči poskočil.
- **Slova studenta jdou označit a přeložit** jako slova tutora. Na kartičku se uloží bez věty, protože v ní může být chyba.
- **Přesunutá tlačítka.** Přehrání zprávy je v hovoru a drilu vedle bubliny tutora. V historii má vlajku „Nahlásit problém“ každá replika, protože podržení anglického slova ho teď označí. Zprávu studenta v hovoru zkopíruje podržení mimo anglická slova.

## Kartičky: jiná správná odpověď, věta na líci a přepisovaná zadání (26. 12. 2026)

Nahlášené potíže: slova na kartičkách jsou vytržená z kontextu a odpověď „computer“ místo „PC“ vyjde jako chyba. Příčiny jsme hledali v databázi z telefonu (153 kartiček, 152 z nich na řadě). Líc, rub a odpověď bez připojení jsou vyzkoušené v emulátoru. Posudek odpovědí ověřily jen testy s napodobeným serverem a na telefonu úprava ještě neběžela. Testů je 794.

- **Správná odpověď jinými slovy se uzná.** Odpověď se s rubem porovnávala jen po písmenech. Když se teď liší, posoudí ji rozhodovací model (`CardAnswerJudge`, `gemini-decision-2`): „Taky správně“, „Skoro správně“, nebo „Jinak, než mělo být“. U mluvené odpovědi se posuzuje její přepis. Bez klíče nebo připojení rub napíše, že to ověřit nejde, a u hodně odlišné odpovědi nedoporučí žádné hodnocení. Zkrácený a plný tvar (didn't, did not) je shoda i bez posudku.
- **Na líci je věta s mezerou.** Pod českým zadáním stojí věta, ze které kartička vznikla, s mezerou místo hledaného výrazu. Ze 153 kartiček v telefonu ji dostane 136, u ostatních výraz v uložené větě není.
- **Údržba už nemění správná zadání.** Zadání o pěti a víc slovech s nejvýš třemi slovy na rubu brala aplikace jako zastaralé. Z „létal jsem / už jsem létal“ tak zbylo „bez určení kdy“ a „byl / byla / bylo“ dávala přeložit při každém spuštění, pokaždé za jeden z 20 denních požadavků na 3.8 Flash.
- **Rozbor lekce má dát výraz do vzorové věty pohromadě,** jinak se z ní mezera udělat nedá. Účinek na model není změřený.
- **Verze z 25. 12. běží na telefonu od 26. 12.** Převod databáze na schéma 6 proběhl v pořádku: 44 lekcí, 1 788 replik, 162 chyb a 153 kartiček.
- **Kartičky v telefonu jsou nové.** Místo 153 jich je 90. Vycházejí ze stejných chyb, mají přesné zadání, výraz o nejvýš čtyřech slovech a větu, ve které je celý. Do 3. 1. jich každý den přibude deset, dřív jich čekalo 152 naráz. U 24 kartiček zůstal postup učení. Všech 162 chyb má příznak `in_flashcard`, takže se vyřazené kartičky samy nevrátí.

## Záloha, kartičky, mazání lekcí, vlastní scénáře a dvě chyby v hovoru (25. 12. 2026)

Na telefonu opravy ještě neběžely. Zálohu, kartičky, mazání lekce a nabídku scénářů jsme vyzkoušeli v emulátoru s Androidem 17. Plánování scénářů, ztišení tutora a zaseknuté spojení ověřily jen testy. Testů je 773.

- **Automatická záloha Androidu neobsahovala databázi.** Pravidla jmenovala oddíly `database` a `file`, Flutter ale databázi ukládá do `app_flutter/`, která patří do oddílu `root`. Teď se zálohuje databáze a nastavení. API klíč ne: je zašifrovaný klíčem, který telefon nevydá, takže se po obnově zadává znovu. Přenos do nového telefonu vezme všechno kromě něj. V emulátoru se po odinstalaci a nové instalaci vrátily lekce i nastavení, se starými pravidly jen nastavení. Použili jsme zkušební zálohovací službu Androidu, záloha přímo do Googlu vyzkoušená není.
- **Naučené kartičky se vracejí.** Kartička, která dosáhla plného zvládnutí, se už nikdy neukázala. Stačily k tomu čtyři „Dobré“ (asi dva týdny) nebo dvě „Snadné“ (čtyři dny), i když tlačítko slibovalo další termín. Teď přijde podle plánu a vrátí se i ty dřív vyřazené. Nejdelší intervaly zůstaly: 60 dní u „Těžké“, 90 u „Dobré“ a 180 u „Snadné“.
- **Tlačítka hodnocení ukazují skutečný termín.** Počítala si ho zvlášť, u nové kartičky třeba „Snadné“ za 3 dny místo 4. Kartička vrácená přes „Znovu“ ukazovala termíny podle starého intervalu. Výpočet je teď jeden, `Flashcard.reviewed`.
- **Lekci, ze které je kartička, jde smazat.** Databáze nedovolí smazat chybu, na kterou kartička odkazuje, a mazání proto končilo hláškou „Nepodařilo se smazat lekci.“ V kopii databáze ze 4. 11. by se to týkalo 14 z 20 lekcí. Kartička zůstane, jen se od smazané chyby odpojí.
- **Vlastní scénář zůstane v nabídce, dokud ho student nepoužije nebo nesmaže.** Plánování nových scénářů (po každé lekci, po smazání lekce a tlačítkem „Přeplánovat“) mazalo všechny nepoužité, tedy i ty, které si student popsal sám. Vlastní scénář má teď v nabídce tlačítko „Smazat scénář“. Když vybraný scénář z nabídky zmizí, zruší se i výběr, dřív by hovor začal tím smazaným.
- **Scénář se spotřebuje, až když v něm student něco řekne,** stejně jako připravené téma. Označil se už při startu, takže zmizel i po chybě mikrofonu nebo spojení. V hlavičce hovoru je díky tomu jeho název, dřív tam stálo jen „Scénář“.
- **Klepnutí na vlnu ztiší tutora do konce odpovědi.** Server o klepnutí neví a odpověď posílá dál, takže tutor za chvilku zase promluvil a mikrofon studenta neposlouchal. `GeminiLiveClient.silenceCurrentTurn` teď zbytek odpovědi zahodí, na další větu studenta tutor odpoví normálně.
- **Spojení, které není do 10 s připravené, se naváže znovu.** Když se neotevřelo ani neskončilo chybou, zůstal hovor na „Obnovování spojení...“ bez konce. Teď po pěti dalších marných pokusech skončí chybou, celkem asi po minutě a půl.

## Kratší otázky tutora (23. 12. 2026)

Účinek na model zatím není změřený a na telefonu úprava neběžela. Testů je 749.

- **Pravidlo v promptu nestačilo.** Otázka má mít nejvýš asi 12 slov, v lekci 46 ale měly otázky v průměru 14,4 slova a 9 z 21 mělo přes 15. Prodlužují je hlavně rozjezdy („Since you prefer avoiding the commercial rush, what kind of…“).
- **Po otázce delší než 15 slov dostane tutor skryté připomenutí** (`LiveTutorPrompts.shorterQuestions`), ať se příště ptá jednou krátkou větou bez rozjezdu. Čeká na konec tahu jako ostatní pokyny, takže tutora nepřeruší. V lekci s kartičkami a na úrovni B2 se neposílá. V lekci 46 by přišlo devětkrát za 40 replik tutora.
- **Souhrn lekce v logu** má nový řádek `tutor_question_words`: průměrná délka otázek a kolik jich bylo delších než 15 slov.
- **Test promptů** měří otázky stejným kódem jako aplikace (`topic_question.dart`) a připomenutí posílá taky. Přepínač `--no-question-reminder` ho vypne.

## Lekce 46 a konec obnovy spojení podle tokenů (23. 12. 2026)

Lekce z 18. 12. trvala 18 minut (39 replik studenta) a běžela na verzi z 13. 12. Opravy na telefonu ještě neběžely. Testů je 742.

- **Spojení se obnovilo 19×.** Aplikace ho obnovovala, když spotřeba (`totalTokenCount`) přesáhla 25 tisíc tokenů. U `gemini-4-live` ji ale server začal počítat jinak: po první replice hlásil 20 524 tokenů (v lekci 45 se skoro stejným promptem 8 327) a za delší repliku studenta až 100 061. V lekcích 33–45 se spojení kvůli tokenům neobnovilo ani jednou. V seznamu změn ani v dokumentaci Live API o tom nic není. Odezvu to nezpomaluje: při spotřebě nad 30 tisíc začal tutor odpovídat průměrně za 145 ms, jinak za 160 ms.
- **Co to v hovoru pokazilo:** po každé obnově tutor znal jen shrnutí a poslední tři výměny. Sedm z devíti rad režiséra odešlo do spojení, které se hned nato zavřelo, a s nimi i jediná kartička, kterou režisér vybral.
- **Podle tokenů se už spojení neobnovuje.** Kontext zkracuje server. Bez souvislého hovoru server spojení ukončí po 15 minutách a hovor naváže shrnutím. Do logu se zapisuje celý rozpis spotřeby, z příští lekce tak půjde poznat, co server počítá navíc.
- **Rozbor lekce dělal nejslabší model** (`gemini-3.1-flash-lite`). Při startu aplikace se připravovala tři témata naráz a všechna narazila na stejné krátké přetížení. `ModelCooldownTracker` to počítal jako tři selhání po sobě a 3.8 Flash i 3.6 Flash vyřadil na hodinu, takže na ně rozbor o 18 minut později nedošel. Selhání během běžícího cooldownu už čekání neprodlužuje, oba modely by se vrátily po třech minutách.
- **Převod databáze na schéma 6** prošel i na kopii skutečné databáze z telefonu (43 lekcí, 1 686 replik, 150 kartiček). Žádný řádek nezmizel ani se nezměnil.
- **Zatím bez úprav:**
  - Otázky tutora měly v průměru 14 slov a 13 z 22 bylo delších než 12, i když to pokyny od 13. 12. omezují. Jednu si student musel celou přeložit. Dvakrát tutor k opravě přidal i otázku k tématu.
  - Tutor se třikrát odmlčel uprostřed věty (8,5 s, 3,2 s a 5,6 s). V lekcích 33–45 se to nestalo ani jednou, příčina není jasná.
  - Rozpoznání rádia se pětkrát spustilo v tiché místnosti na tišší slova studenta. Větu neuřízlo.
  - Překlad slova „sweaty“ vyšel jako „zahoocené“ (flash-lite). Překlady byly ten večer i pomalé, v průměru 3,3 s, nejspíš kvůli přetížení modelu.

## Úklid stromu projektu (23. 12. 2026)

Kód se jen přesunul, aplikace se chová stejně. Testů je 742.

- **Složky v `features/` odpovídají záložkám:** `call` (Hovor), `drill` (Dril), `flashcards` (Kartičky), `progress` (Pokrok) a `settings` (Profil). Hovor a Dril byly dřív dohromady v `conversation` a spodní lišta ve `skeleton`, teď je v `navigation`. Historie lekcí je v `progress`, kde se zobrazuje. Bubliny a překlad slov, které používá víc záložek, jsou v `chat`.
- **Tři obrazovky mají nové názvy:** `CallScreen` (dřív `VoiceTutorScreen`), `DrillScreen` (dřív `ConversationScreen`, i když ukazovala dril) a `MainScreen` (dřív `SkeletonScreen`).
- **Složka `flashcards` je v `lib/` jen jedna.** `services/flashcards` zanikla: kartičky v hovoru patří k hlasovému tutorovi (`services/agents/voice_tutor/`), jejich tvorba k ostatním službám Gemini (`services/gemini/`). Připomínky jsou v `services/system` a složky o jediném souboru v `core/` zmizely.
- **Testy leží na stejném místě jako kód.** U jedenácti to neplatilo nebo se jmenovaly jinak, dva z nich se připojily k existujícím souborům. Hlídá to `test/architecture_test.dart`.
- **VS Code ukazuje jen soubory projektu** (`.vscode/settings.json`). Sestavení nechává v `build/` a `.dart_tool/` zhruba 4 GB a přes tisíc souborů `.txt`, které git ignoruje.
- **Smazané zbytky, které nic nepoužívalo:** poznámky jiného nástroje z července (`.artifacts/`), text `docs/výzkum.txt` a staré pokusy s promptem v `tool/prompt_eval/private/`. Zadání a výsledky testů, na které odkazuje návod, zůstaly.

## Refaktor, knihovny a modely Gemini (23. 12. 2026)

Na telefonu úpravy ještě neběžely. Testů je 741, před úpravami jich bylo 663.

**Modely**

- **Názvy modelů jsou jen v `GeminiModels`.** Služby používají řady podle úlohy (`quality`, `background`, `interactive`, `transcription`, `speech`), takže se nový model přidá a vypnutý smaže na jednom místě. Hlídá to `test/architecture_test.dart`.
- **Gemini Helium** (vydaný 18. 12., nástupce `gemini-4-hydrogen`) je v řadě `quality` druhý za 3.8 Flash a jde vybrat pro chat. Uložená volba Hydrogen na něj přejde sama. Na bezplatném klíči rozebral krátkou vymyšlenou lekci za 20 s, s úrovní přemýšlení `medium` za 12 s, proto ji krátké úlohy posílají. Kvalitu rozboru proti 3.8 Flash jsme neporovnali.
- **Rozhodčí kartiček** používá `gemini-decision-2` (vydaný 15. 12., stejné limity jako první verze).
- **Hlasový model zůstává `gemini-4-live`.** Doporučený nástupce `gemini-live-1` (16. 12.) má na bezplatné úrovni jen 20 požadavků denně a 5 za minutu.

**Knihovny**

- Nejnovější verze mají všechny přímé závislosti kromě `xml` (7.2 potřebuje Dart 3.14), hlavní verzi změnil jen `google_fonts` (8 → 9). AGP 9.1, Kotlin 2.4 a Gradle 9.3.1 zůstaly na verzích, se kterými zakládá projekty Flutter 3.47.5.
- `google_fonts` 9 bere `TextTheme` z balíčku `material_ui`, písmo proto stylům nastavuje `AppTheme._withAppFont`. Vzhled je stejný.
- `pubspec.yaml` vyžaduje Dart 3.13, závislosti ho chtěly už dřív. Vygenerovaný `app_database.g.dart` má kvůli tomu jiné formátování.
- CI používá `actions/checkout@v7` a analyzuje i `tool/`. Report Gradlu v `android/build/` už není v gitu.

**Kód**

- **Modely střídá jedna třída, `ModelWaterfall`.** Rozbor, překlad, výslovnost, opravný přepis a syntéza řeči měly každý vlastní smyčku a lišily se v tom, po které chybě zkusí další model. Opravilo se tím:
  - rozbor skončil, když se spojení zaseklo na celý časový limit nebo server vrátil 502 či 504, místo aby zkusil další model,
  - model, který neexistuje (404), zkoušel rozbor, překlad i opravný přepis při každém dotazu znovu, teď se na 12 hodin vynechá,
  - text chyby („Chybí API klíč pro překladač“) se vrátil jako překlad a šel uložit do kartiček,
  - model vybraný v Nastavení se používal, jen dokud některé úloze neodpověděl jiný. Krátké úlohy totiž začínají modelem, který naposledy odpověděl, a ten byl společný pro všechny: po radě režiséra šel chat i dril na flash-lite. Teď si ho každá řada pamatuje zvlášť.
- **Okno překladu slova:** stav a akce má `WordTranslationController`, hledání a rozšiřování fráze `PhraseSelection`. Opravené chyby:
  - „Vrátit“ smazalo i kartičku, která existovala už dřív, a s ní postup učení. Okno teď napíše „Tuhle kartičku už máš“ a nic nesmaže.
  - Když se nová fráze nepřeložila, „+ Uložit“ k ní uložilo předchozí překlad.
  - Rozšíření fráze našlo slovo i uvnitř jiného („is“ v „This“) a u opakovaného slova vzalo první výskyt místo klepnutého.
  - Při rozšíření uložené fráze se její kartička smazala dřív, než byl nový překlad hotový.
  - Hovor zůstal pozastavený, když bublina s klepnutým slovem mezitím zmizela.
- **Gemini Live:** zprávy pro server a čtení jeho odpovědí jsou v `live_protocol.dart` (čistý Dart), `GeminiLiveClient` řídí jen spojení. Chování se nezměnilo. Test promptů posílá stejné nastavení jako aplikace, dřív měl vlastní kopii.
- **Databáze (schéma 6):** doplnění sloupců a oprava kartiček proběhnou jednou při převodu ze starší verze, dřív běžely při každém startu. Chybějící sloupce se poznají z definice tabulek, dosud se vypisovaly ručně a `memory_briefing` mezi nimi chyběl. Kartička se kontroluje a ukládá v jedné transakci, takže stejné slovo uložené dvakrát naráz nevytvoří duplikát.

## Úklid projektu (13. 12. 2026)

- **Bubliny v chatu:** `ChatBubble` a `SmartChatBubble` jsou jedna bublina. Opravy do chytré bubliny nikdo neposílal, takže karta oprav se nikdy neukázala. Zmizela i s přepínačem „Chytré bubliny“, tlačítko na přehrání zprávy tutora zůstalo. Opravy s tlačítkem do kartiček jsou v detailu lekce.
- **Obrazovka „AI agenti“ zrušena.** Opakovala výběr scénářů a témat před hovorem a výsledky z Pokroku.
- **Nepoužívaný kód a jeho testy:** staré názvy barev, logovací metody, typy chyb, parametry widgetů a generátor náhodných slovíček.
- **Připomínky nikdy nepřišly:** v manifestu chyběly přijímače naplánovaných notifikací, aplikace nežádala o povolení a čas se bral v UTC. Opraveno, na telefonu zatím nevyzkoušeno. Když telefon notifikace nepovolí, přepínač zůstane vypnutý.
- **Výběr modelu chatu** už nenabízí Gemini 4 Carbon, Neon a 3.1 Pro, na bezplatném klíči vždy vrací 429.
- **README** má jen návod a otevřené body, deník je tady.
- **Jen Android:** složky iOS, macOS, Linux, Windows a web byly nepoužité šablony. Kdyby byla některá potřeba, vytvoří ji `flutter create --platforms=ios .` (a podobně).

## Nový model, tři témata před hovorem a úpravy po lekcích 39–43 (13. 12. 2026)

Na telefonu proběhla krátká lekce 44 (bez úprav pro zvuk v pozadí) a lekce 45 (s nimi, rádio se ale do mikrofonu skoro nedostalo). Úpravy po lekci 45 na telefonu ještě neběžely. Testů je 686.

- **Výchozí hlasový model je `gemini-4-live`** (vydán 2. 12.). Na bezplatném klíči přijal nastavení aplikace beze změny a začal odpovídat za 0,16–0,46 s, `gemini-3.8-live` za 0,83–0,99 s (5 pokusů s každým). Předchozí model zůstává v kódu jako `GeminiModels.livePreviousVoiceModel`. Z výběru modelu chatu zmizel `gemini-4-argon`.
- **Tři témata před hovorem:** místo jednoho tématu se nabízí jedno z minula, jedno náhodné a jedno ze zpráv (`TopicKind`). Student jedno vybere a každé může vyměnit za jiné. Nabídka i výběr se ukládají do `userProfile.preparedTopic`, schéma databáze se nemění.
  - *Z minula* vybírá jen z oblastí, o kterých jste už mluvili (`TopicPlanner.plan` s `discussedOnly`): losuje tři ze šesti nejdéle čekajících. Po každé lekci se připraví znovu.
  - *Náhodné* je dosavadní divoká karta. Platí tři dny, pravidlo „každé třetí téma je náhodné“ zmizelo.
  - *Ze zpráv* stahuje `NewsFeedService` osm veřejných kanálů RSS (The Guardian, BBC, ČT24) a vybírá z nich flash-lite model. Zprávy se neberou od modelu, protože by si je vymyslel: titulek, shrnutí, odkaz a čas vydání jsou z kanálu. Do požadavků na weby se neposílá nic o studentovi.
  - Zpráva je nejvýš 48 hodin stará a každá se nabídne jen jednou (`OfferedNews` si odkazy pamatuje 60 dní). Model navíc dostane nabídnuté titulky, aby nevybral jiný článek o téže události, a vynechá oblasti posledních dvou zpráv. Bez toho ve zkoušce vybral třikrát ze čtyř zprávu o technologiích.
  - Tutor dostane shrnutí zprávy v systémovém promptu a nesmí k ní nic přidávat.
- **Evidence témat byla neúplná:** 24. 11. zpětné doplnění selhalo, o půl hodiny později zapsal témata rozbor lekce 39 a neprázdná evidence se brala jako hotová. Chybělo 27 starších lekcí a jejich oblasti se nabízely jako nové. `TopicHistoryBackfill` teď doplní každou rozebranou lekci, která v evidenci není, a příznak dokončení má nový klíč, takže po aktualizaci proběhne znovu.
- **Přetížený server není odmítnuté nastavení (lekce 43):** server zavřel spojení s kódem 1011 „high demand“, aplikace to vzala jako odmítnuté nastavení a vypnula zkracování kontextu. Teď se jen připojí znovu.
- **Rádio nebo cizí řeč v pozadí:** aplikace hlas nerozpoznává, řídí se hlasitostí. S puštěným rádiem proto nepoznala, že student domluvil (ticho nikdy nepřišlo), a rádio brala jako jeho řeč. `BackgroundSoundGate` si teď pamatuje, jak hlasitý student v hovoru bývá. Když po jeho domluvení zní dál něco aspoň o 10 dB tiššího, zvedne práh těsně nad to. V tiché místnosti se nemění nic, ani když student mluví o hodně tišeji než předtím.
  - Ověřeno jen simulací se syntetickými hlasy (hovor o třech replikách, rádio o 8 až 22 dB tišší než student, bloky 40 a 80 ms). Dřív se s rádiem konec repliky nepoznal skoro nikdy. Teď od rozdílu 12 dB pokaždé, při 10 dB většinou a při 8 dB ne.
  - Začátek hovoru s rádiem: v lekci 44 (13. 12.) rádio otevřelo řeč studenta ještě před úvodem tutora a tutor celou lekci mlčel. Než student poprvé promluví, srovnává se proto s jeho obvyklou hlasitostí (0,21 podle lekcí 39–43) a první vteřiny, než se pozná, jestli v místnosti něco zní, se jako student bere jen zřetelný hlas. Práh je na začátku asi 0,118, zvuk na pozadí v lekci 44 měl v logu nejvýš 0,089. V simulaci rádio úvod nepřerušilo od rozdílu 18 dB.
  - Neřeší rádio hlasité jako student, rádio, které začne hrát až po chvíli ticha (do první věty studenta po něm se bere jako řeč), ani řeč přes sebe.
  - Log lekce má každých 10 s zvuku řádek „Hlasitost za 10 s“ a při změně řádek s 📻. Podle nich se dají meze doladit na telefonu.
- **Úpravy po lekci 45:**
  - Tutor na „nevím, co myslíš“ položí stejnou otázku jednodušeji, a když student neví ani podruhé, otázku opustí. Když mění téma, hned k němu položí konkrétní otázku (dřív skončil u „Let's talk about something else instead!“). Režisér v otázce, které student nerozuměl, nepokračuje a nepřevádí téma na práci a projekty studenta.
  - K tématu ze zpráv tutor netvrdí, jestli se někomu něco stalo nebo jak to dopadlo, když to ve zprávě není.
  - Na úrovni B1 mluví v krátkých větách, otázky mají nejvýš asi 12 slov a těžší slovo hned řekne i jednoduše. V lekci 45 mluvil na studenta moc složitě.
  - Mazání zvládnutých chyb z profilu nikdy nic nesmazalo: rozbor popsal jev vlastními slovy a v profilu se hledal stejný text (lekce 39–45: pětkrát naprázdno). Rozbor teď dostane chyby z profilu očíslované a vrátí čísla těch, které student řekl správně sám od sebe a znovu je neudělal. Rozbor starší lekce chyby z novějších nemaže.
  - Test promptů (`tool/prompt_eval`) nešel po přidání zpráv spustit, protože sestavení promptů importovalo načítání zpráv a s ním Flutter. Datové třídy jsou teď v `news_item.dart` a hlídá to `test/architecture_test.dart`.
- **Chat se během hovoru zase posouvá sám:** od 24. 11. se posouval, jen když byl konec po přidání zprávy blíž než 140 px, takže jedna delší replika posouvání do konce hovoru vypnula. `FollowEndScroll` teď sleduje konec, dokud student sám neposune nahoru, a znovu začne, když se ke konci vrátí.

## Doladění evidence témat, promptů a modelů (24. 11. 2026)

Úpravy navazují na kontrolu Free Tier modelů, logů z telefonu (`latest.log`, `session_36.log` až `session_38.log`) a databáze témat (`topic_history`):

- **Modely pro Free Tier (ověřeno 24. 11. 2026):** `gemini-4-neon`, `gemini-4-carbon`, `gemini-4-argon`, `gemini-omni-1.2-flash` a `gemini-3.1-pro-preview` mají na bezplatné úrovni `limit: 0` (429); v UI výběru modelu v Nastavení jsou nově označené jako *Placený tarif*. `gemini-4-hydrogen` a Gemma 4 (`gemma-4-31b-it`, `gemma-4-26b-a4b-it`) na Free Tier jsou, ale často vrací 503. `gemini-2.5-flash-lite` už vrací 404. Spolehlivě a rychle na Free Tier běží `gemini-3.5-flash-lite` (500 RPD), `gemini-decision-1` (10 000 RPD) a `gemini-3.8-live`.
- **Odolná evidence témat (`topic_history`):**
  - Zpětné zařazení starších lekcí (`TopicHistoryBackfill`) nově používá `geminiTopicBackfillClientProvider` (jen `3.5-flash-lite` a `3.1-flash-lite`, od 24. 11. večer bez záložních 3.6 a 3.8 Flash, aby jejich limit 20 RPD zůstal rozboru lekcí), takže na Free Tier nepadá na 503/limit 20 RPD, a příznak dokončení uloží jen tehdy, když opravdu zapíše témata (nebo když v DB žádné starší lekce nejsou).
  - `loadTopicPlan` při prázdné `topic_history` kontroluje, zda už proběhl backfill u existujících lekcí; dokud nedoběhne, vrátí prázdný plán, aby nedávno probrané oblasti neoznačil jako „nové“.
  - `TopicPreparationAgent` vynechává nedávno navržené `areaId` při opakovaném klepnutí na *Jiné téma*; `VoiceTutorAgent` po hovoru s alespoň jednou replikou studenta připravené téma spotřebuje (`consumeTopic()`) a při přepnutí tématu během hovoru posouvá nabídku na další oblasti; `ScenarioPlannerAgent` před plánováním spustí backfill.
  - Reset paměti v Nastavení nově smaže i `topic_history` a příznak backfillu; obnova ze zálohy příznak backfillu vyčistí; `HistoryTopicTab` zobrazuje nad názvem tématu i název jeho oblasti; oblast `uceni` nekolizuje se stop-biasem proti „škole a dětem“.
- **Odstranění kolizí v promptech a opakování režiséra:**
  - `VoiceDirectorAgent` si pamatuje své poslední 4 rady v hovoru (`_recentWhispers`), dostává `scenarioContext` při role-play (aby neutíkal do nepodstatných drobností a nepřepínal mimo scénář) a loguje správně `flash-lite`.
  - V `SystemPromptBuilder` sjednoceny pokyny k faktům z profilu a `memoryBriefing` (odstraněno protichůdné „na fakta přirozeně navaž“, plánovač scénářů s `TopicPlan` nedostává `memoryBriefing`), sjednoceno pravidlo jedné otázky u jednoslovných odpovědí, nahrazeny IT příklady u režiséra a tutor dostává jen instrukci pro svou aktuální CEFR úroveň.

## Úpravy po lekcích 36–38 (21. 11. 2026)

Úpravy vzešly ze sledování lekcí 36 až 38 naživo a z rozboru všech lekcí v databázi. Testů je 617.

- **Build:** `flutter_local_notifications` 23 vyžaduje compileSdk 37 (`androidx.core` 1.19). Aplikace i pluginy (vynucení v `android/build.gradle.kts`) kompilují proti 37, AGP zůstal na 9.1.0.
- **Chat po hovoru:** po ukončení hovoru zůstával chat bez ovládání a výběr tématu vrátil jen restart aplikace. `stopSession` teď zprávy maže, přepis zůstává v historii.
- **Skákání mezi tématy (lekce 36):** režisér radil změnu tématu, i když ji sám hlásil jako zbytečnou, rada z dřívějška přebila nové téma studenta a zacyklení „repeat your answer“, když tutor studentovi nerozuměl, spustilo vynucenou změnu tématu i detekci frustrace. Režisér teď s `needsPivot=false` rozvíjí aktuální téma, rada má podmínku „jen když ještě sedí“, opakovanou žádost o zopakování řeší pokyn `breakRepairLoop` (téma se nemění) a po zásahu se nuluje počítadlo krátkých odpovědí. Pokyn při frustraci zjednoduší otázku ke stejnému tématu.
- **Ověření krátké repliky:** varování „se do N ms hlasu nevejde“ se zapisovalo i u ověření zrušeného pokračující řečí. Kontrola je teď až v `_finishShortUtterance`. Přepisovač si z útržků kolem 0,2–0,5 s vymýšlí celé česko-anglické věty, pojistka je zahodí (viz *Otevřené body*).
- **Hovory se točily kolem práce a IT:** v 22 z 34 lekcí otevřel práci nebo IT tutor, student jen ve 3. Rozbor po lekci zapisoval do paměti, ať se hovor zaměří výhradně na IT, tutor měl navázat na doporučené téma z paměti a plánovač scénářů na ně navazovat musel (tři scénáře o IT). Test na Gemini se současným profilem: starý prompt stočil k IT 5 ze 6 tahů tutora, nový žádný.
- **Evidence témat (`topic_history`, schéma 5):** rozbor po lekci zařadí probraná témata do jedné z 22 oblastí katalogu (`TopicCatalog`). Starší lekce se při prvním spuštění doplní ze souhrnů jedním dotazem (`TopicHistoryBackfill`). `TopicPlanner` z evidence spočítá, které oblasti odpočívají (2, 4, 7 dní podle počtu lekcí, nejvýš podle nastavení *Návrat k probranému tématu*, výchozí týden), a nabídne tři oblasti, aspoň jednu novou. Nabídku dostává příprava tématu (místo přepisů a souhrnů minulých lekcí), plánovač scénářů (každý scénář z jiné oblasti), režisér při změně tématu, úvod volného pokecu, tlačítko Jiné téma i změna tématu při zacyklení. Kartičky se k tématu vybírají, téma se kvůli nim nemění. Briefing pro příště téma nedoporučuje.

## Úpravy po lekci 33 (17. 11. 2026)

Úpravy vzešly z logu lekce 33 (17. 11., 20 minut se souvislým hovorem a jedním vypnutím Wi-Fi). Komprese kontextu v ní zasáhla třikrát a hovor běžel do výpadku Wi-Fi na jednom spojení. Úpravy na telefonu ještě neběžely v lekci. Testů je 582: časomíra a pauza na pozadí po jednom přidaly, dva testy opakování navázání nahradil jeden.

- **Časomíra hovoru:** hlavička hovoru ukazuje vpravo od názvu, jak dlouho hovor trvá (`MM:SS`). Během pauzy se zastaví, délka lekce v historii pauzy zahrnuje.
- **Dávkový překlad kartiček:** dvakrát selhal, model místo JSONu odpověděl jako tutor („Well, I think there is a little misunderstanding here…“). `GeminiBatchClient` bez zadaného systémového promptu posílal prompt hlasového tutora. Teď `system_instruction` posílá jen se zadaným promptem.
- **Navázání po výpadku sítě:** server mrtvé spojení držel ještě 18 s po výpadku Wi-Fi. Všechna čtyři opakování navázání tokenem po 2 s skončila `1008 … already connected to an existing client` a hovor dostal shrnutí až asi 13 s poté, co se síť vrátila. Klient teď token zahodí po prvním takovém odmítnutí a nové spojení naváže za 0,3 s místo po 2 s prodlevy mezi pokusy. Okamžité navázání platí pro každé odmítnuté nastavení, ubírat se dá nejvýš třikrát.
- **Denní připomínky:** plánují se přes `inexactAllowWhileIdle`. Přesné budíky na Androidu 14+ vyžadují zvláštní oprávnění (`exact_alarms_not_permitted`).
- **Souvislý hovor je výchozí:** přepínač v Nastavení je bez „(zkušební)“ a bez uložené volby je zapnutý. Lekce 28, 29 a 33 ověřily navázání po pauze, kompresi kontextu i návrat ke shrnutí po výpadku sítě.
- **Odchod na pozadí hovor pozastaví** (`AppLifecycleState.hidden` a `paused`). Aplikace nemá službu na popředí, takže jí Android na pozadí ztlumí mikrofon. Tutor by slyšel ticho a server by spojení po chvíli zavřel. Po návratu hovor zůstane pozastavený a pokračuje se klepnutím na Pokračovat. Stav `inactive` (lišta oznámení, systémový dialog) hovor nepozastaví.
- **Smazaná `history_screen.dart`:** obrazovka se v aplikaci nepoužívala, historie lekcí je v Pokroku. Její testy teď ověřují záložku `LessonHistoryTab`.
- **Lekce 30 a 32 (pozorování):** server třikrát nepotvrdil konec řeči studenta a agent spojení obnovil. Pokaždé šlo o spojení bez tokenu, dvakrát hned po navázání. V tu dobu vracely 503 i textové modely, nejspíš tedy šlo o zaseknutí serveru (viz *Otevřené body*, bod 7).

## Úpravy z otevřených bodů (17. 11. 2026)

Úpravy navazují na body 16–20 v *Otevřených bodech* a na poznatky z lekcí 28 a 29. Na telefonu ještě neběžely. Počet testů vzrostl z 575 na 581.

- **Ověření modelů Gemini 4 (`GEMINI_API_KEY`):** `gemini-4-hydrogen` na bezplatné úrovni je (nevrátil 429 `limit: 0`), ale dva dotazy se strukturovaným JSON schématem vypršely po 25–30 s bez odpovědi a prostý dotaz vrátil `HTTP 503` (stejně přetížený jako `gemini-3.8-flash`). Zařazení před `3.8-flash` by čekání jen zdvojnásobilo, takže v pořadí zůstává beze změny. `gemini-4-argon` vrátil `HTTP 429` s `limit: 0` pro Free Tier. `gemini-3.8-flash` a `gemini-3.6-flash` vrátily `HTTP 503`, `gemini-3.5-flash-lite` odpověděl `HTTP 200`.
- **Detekce opakování tutora (bod 20):** `repeatedTurnSimilarity` nyní vyžaduje podobnost aspoň se dvěma předchozími promluvami v historii (`minMatches = 2`). Jedno zopakování otázky (když student nerozuměl, po výpadku sítě nebo při návratu po opravě) téma nemění; tichá změna tématu se pošle až potřetí.
- **Delší cooldown při opakovaném přetížení a preference funkčního modelu (bod 17):** `ModelCooldownTracker` při po sobě jdoucích selháních (mimo 429) prodlužuje cooldown (×1 → ×5 → ×20, u 3 min tedy 3 → 15 → 60 minut), dokud model neuspěje. `GeminiBatchClient` si pamatuje poslední funkční model a u krátkých úloh (`shortTaskTimeout`) s ním začíná; rozbor lekce (`longTaskTimeout`) dál začíná nejsilnějším dostupným modelem mimo cooldown.
- **Detekce krátkých odpovědí / frustrace (bod 18):** `_flushUserTranscript` kontroluje délku skutečné řeči (`utterance.voicedMs >= 3000`) místo celé nahrávky (`audioMs`), která zahrnovala i 2 s ticha na konci a úvod z `PreRollBuffer`.
- **Jednoslovné kartičky v pokecu (bod 19):** `ConversationCards.completeBy` s `includeSingleWords: false` splní doslova jen víceslovné výrazy; jednoslovné cíle (`matchingSingleWords`) ověřuje `LessonCardJudge` podle významu z české strany a slovního druhu.
- **Export zálohy a úklid mrtvého kódu (bod 16):** `BackupService.exportBackup()` kopíruje databázi do dočasného souboru zálohovacím API SQLite (`_copyDatabase`), takže funguje bezpečně i při otevřeném spojení a se soubory WAL. Z `GeminiLiveClient` a `VoiceTutorAgent` byla odstraněna nepoužívaná obsluha `toolCall`.

## Úpravy po lekcích 28 a 29 (14. 11. 2026)

Úpravy vzešly z logů lekce 28 (12. 11., deset minut pokecu se zapnutým souvislým hovorem, jedním vypnutím Wi-Fi a několika pauzami) a lekce 29 (12. 11., skoro 18 minut se souvislým hovorem bez výpadku). Na telefonu ještě neběžely. Počet testů vzrostl z 571 na 575.

- **Komprese kontextu funguje, jen později, než bylo nastaveno:** v lekci 29 spotřeba tokenů rostla až na 24 404 a v dalším tahu spadla na 14 192. Tutor po zkrácení navázal na to, co student řekl o dva tahy dřív. Práh byl 20 000, server ho ale počítá jinak než `usageMetadata.totalTokenCount`. Zkrácení tak přišlo jen 600 tokenů pod hranicí 25 tisíc, při které agent spojení obnovuje se shrnutím, a o trochu delší tah by kompresi zmařil. Práh je teď 16 000, zkracování má přijít kolem 20 tisíc.
- **Lekce 29 běžela 17 minut 37 vteřin na jednom spojení** (39 odpovědí tutora, sedm pauz do 35 s, žádná obnova spojení, žádný `goAway`). Prostřední reakční doba tutora byla 1 041 ms, nejdelší 2 252 ms.
- **Rozbory lekcí 27, 28 a 29 jsou hotové.** Lekci 27 dokončilo automatické opakování, lekci 29 rozebral až `gemini-3.1-flash-lite` (3.8 Flash i 3.5 Flash-Lite vrátily 503).
- **Nové modely Gemini 4** (`gemini-4-carbon` z 10. 11. a `gemini-4-hydrogen` z 12. 11.) jsou v seznamu modelů pro textový chat. Modely, které aplikace používá jinde, se nezměnily a žádný nemá ohlášené vypnutí kromě `gemini-3.1-flash-lite` (7. 5. 2027).

- **Souvislý hovor na telefonu, co se potvrdilo:** server pole `sessionResumption` i `contextWindowCompression` přijal a hned poslal token. Po dvouminutové pauze zavřel spojení pro nečinnost (1008), nové spojení se přihlásilo tokenem a tutor pokračoval v hovoru bez shrnutí. Spotřeba tokenů navázala (11 992 před pauzou, 12 945 po první odpovědi po ní), kontext tedy na serveru zůstal.
- **Navázání po výpadku sítě:** deset vteřin po vypnutí Wi-Fi server navázání odmítl s kódem 1008 a důvodem „BidiGenerateContent session is already connected to an existing client“. O konci starého spojení ještě nevěděl. Klient token zahodil, hovor dostal shrnutí a tutor po něm navázal na téma. Teď klient při tomhle důvodu token nechá a navázání zkusí znovu, nejvýš čtyřikrát po 2 s (`LiveSessionContinuity.retryWhileStillConnected`). Když server spojení uvolní, log zapíše, za jak dlouho. Jinak přijde shrnutí jako dosud, jen asi o 10 s později. Opakování v lekci 33 ani jednou nevyšlo a od 17. 11. ho klient nezkouší (*Úpravy po lekci 33*).
- **Ukončování lekce:** uložení posledních replik čeká až 8 s na opravný přepis a hovor během toho vypadal jako běžící. Student klepl na Pauzu a Pokračovat, mikrofon se zapnul znovu, spojení se navázalo znovu a obojí zůstalo po konci lekce viset. Hned po klepnutí na Ukončit je teď na displeji „Ukončuji lekci…“ (`TutorState.ending`) a tlačítka jsou neaktivní. Pauza, pokračování, psaný text, změna tématu ani návrat z pozadí během ukončování nic nespustí.
- **Rozbor při přetížení všech modelů:** rozbor lekce 28 skončil chybou, všech pět modelů vrátilo 503. Takový rozbor se teď zopakuje po návratu do aplikace nebo po jejím spuštění, stejně jako rozbor bez sítě (`GeminiOverloadedException`).
- **Ověřeno na telefonu z úprav 11.–12. 11.:** souhrn lekce 28 hlásí „user: 15, tutor: 16“, průměrnou délku odpovědi 8,8 slova a prostřední reakční dobu tutora 1 061 ms (nejdelší 1 516 ms). Po spuštění aplikace se sám zopakoval rozbor lekce 27 („Opakuji rozbor lekce 27“).

## Úpravy po lekci 27 (12. 11. 2026)

Úpravy vzešly z logu lekce 27 (11. 11., čtyři minuty pokecu, první lekce po revizi kódu) a z porovnání s logy lekcí 8–26. Souvislý hovor a kontroly v CI na telefonu ani na GitHubu ještě neběžely. Počet testů vzrostl z 542 na 571.

- **Reakční doba tutora:** metrika `ai_response_latency` hlásila 0–2 ms, protože se konec řeči studenta zapsal až s první odpovědí tutora. Podle časů v logu tutor odpovídal za 0,8–2,7 s. Čas se teď zapisuje ve chvíli, kdy aplikace ohlásí konec řeči, a souhrn lekce přidá prostřední a nejdelší reakční dobu.
- **Repliky studenta v souhrnu lekce:** souhrn lekcí 17–27 hlásil „user: 0“ a průměrnou délku odpovědi neznal. Počítal se jen živý přepis nahrávek kratších než 3 s, jenže nahrávka obsahuje i 2 s ticha na konci, takže podmínku splnily jen jednoslovné odpovědi. Teď se počítá každá replika uložená do přepisu.
- **Rozbor přerušený ukončením aplikace:** lekce 27 zůstala bez rozboru. 3.8 Flash i 3.6 Flash vrátily 503 a aplikace skončila osm vteřin po hovoru, dřív než odpověděl flash-lite. Oprava z 11. 11. opakovala jen rozbory, kterým chyběla síť. Seznam (`unfinished_analyses`) teď obsahuje i rozbor, který právě běží, takže se po dalším spuštění zopakuje. Rozbor, který selhal z jiného důvodu, se sám neopakuje. Lekci 27 je potřeba rozebrat ručně tlačítkem „Analyzovat“, vznikla ještě se starým seznamem.
- **Souvislý hovor (zkušební, vypnuto):** nový přepínač v Nastavení. Zapnutý hovor požádá server o token pro navázání na stejný hovor (`sessionResumption`) a o průběžné zkracování kontextu (`contextWindowCompression`, od 20 tisíc tokenů na 13 tisíc). Po výpadku se nové spojení přihlásí tokenem a shrnutí od režiséra se neposílá. Obě pole patří přímo do zprávy `setup`. Dřívější pokus měl kompresi v `generationConfig`, což může být důvod, proč ji server odmítal. Podrobnosti jsou v oddílu *Jak funguje Gemini Live Audio Pipeline*, bod 7, a v *Otevřených bodech*, bod 12.
- **Co server posílá sám:** `sessionResumptionUpdate` chodí jednou na začátku každého spojení, i když o něj aplikace nežádá. Log teď zapíše, jestli zpráva nese token a jestli na hovor jde navázat (samotný token ne).
- **Pravidla struktury jako test:** `test/architecture_test.dart` hlídá směr závislostí, délku souborů, jediné místo s `Dio` a klíč mimo adresu požadavku. `.github/workflows/ci.yml` pouští analýzu a všechny testy při každém pushi.
- **Klient pro Live jde testovat bez sítě:** `GeminiLiveClient` dostává funkci, která otevírá WebSocket, a testy mu podstrčí vlastní kanál.

## Úpravy po revizi kódu (11. 11. 2026)

Úpravy vzešly z pročtení kódu, ne z lekce. Na telefonu ještě ověřené nejsou, body k ověření jsou v oddílu *Ruční test na zařízení*. Počet testů vzrostl z 520 na 542.

- **Padající test:** test `detects a copied opening…` čekal shodu prvních 20 znaků, ale `repeatedTurnSimilarity` jich od opravy citované věty porovnává 40. Test odpovídá kódu a testy ze zatoulaného `test/tutor_text_analysis_test.dart` jsou sloučené do `test/services/agents/voice_tutor/tutor_text_analysis_test.dart`.
- **Úvodní replika na pomalé síti:** tutor zkusil pozdravit jen jednou, vteřinu po zapnutí mikrofonu. Když spojení v tu chvíli ještě nebylo připravené, úvod se neposlal a tutor mlčel, dokud nepromluvil student. `GeminiLiveClient` teď ohlásí potvrzené nastavení (`onSetupComplete`) a čekající úvod se pošle hned potom. Časovač úvodu z ukončené lekce už nepošle úvod lekce následující.
- **Nepovedený start hovoru:** displej se rozsvítil ještě před kontrolami a větve s chybou ho nezhasly. Po chybě mikrofonu navíc zůstala lekce v databázi otevřená do příštího startu. Bez API klíče se teď displej nerozsvítí vůbec a start, který selže po založení lekce, hovor ukončí jako každý jiný (`_failStart`). Když lekci nejde založit, ukáže se skutečný důvod místo „Neočekávaná chyba při startu: Failure(…)“.
- **API klíč v logu:** klíč byl v adrese požadavku a Dart adresu vypisuje do textu výjimek (`WebSocketException: Connection to '…?key=…' was not upgraded`, `HttpException: …, uri = …`). Takové výjimky se logují na zhruba dvaceti místech a log se stahuje z telefonu k rozboru. REST volání teď posílají klíč v hlavičce `x-goog-api-key`. Adresa spojení s Gemini Live klíč obsahuje dál, proto logger každý řádek před výpisem projde a klíč nahradí hvězdičkami (`L.redact`). Starší logy v telefonu a dříve stažené soubory klíč obsahovat můžou.
- **Rozbor lekce v jedné transakci:** opakovaný rozbor nejdřív smazal ten předchozí a nový pak zapisoval po částech. Když zápis spadl (třeba na nečekaném tvaru odpovědi modelu), zůstala lekce bez chyb i kartiček. Smazání i zápis teď běží v jedné transakci (`_saveAnalysis`) a při chybě zůstane předchozí rozbor celý.
- **Rozbor čekající na síť přežije ukončení aplikace:** seznam lekcí, kterým při rozboru chyběla síť, byl jen v paměti. Teď je i v nastavení aplikace (`analyses_awaiting_network`) a rozbor se zopakuje také po spuštění aplikace, jakmile se načte API klíč.
- **Obnova ze zálohy:** import smazal soubor databáze a zálohu zkopíroval na jeho místo. Kontroloval jen 16 bajtů hlavičky, takže poškozený soubor nebo přerušené kopírování znamenaly ztrátu dat. Obrazovky si navíc databázi po zavření hned otevřely znovu a soubor se pak vyměnil pod otevřeným spojením, které dál četlo i zapisovalo do smazaného souboru. Záloha se teď nejdřív ověří (`PRAGMA integrity_check` a tabulky `sessions` a `transcripts`), původní data se uloží do `db.sqlite.bak` a obsah zálohy se do databáze zapíše zálohovacím API SQLite v jedné transakci. Soubor databáze se nemaže ani nepřejmenovává. Export zálohy se nezměnil.

## Úpravy po ručním testu (9. 11. 2026)

Úpravy vzešly z lekce 26 (pokec s častými pauzami) a z jejího rozboru.

- **Kontext po pauze:** během dvouminutové pauzy server zavřel spojení pro nečinnost (1008) a klient ho navázal znovu bez kontextu hovoru. Teď nové spojení kontext dostane a pauza zůstane.
- **Podezřele krátký přepis až od 7 s:** zopakované „their parents“ mívá i s tichem na konci 4 s, takže se zbytečně ptal další model.
- **Hlas v pozadí:** mikrofon zachytil 240 ms cizího hlasu v místnosti. Ověření krátké repliky z toho podle otázky tutora vymyslelo celou větu a Tudor na ni odpověděl. Krátká replika se teď ověřuje bez repliky tutora a přepis delší, než se do zachyceného hlasu vejde (tři slova a další na každých 150 ms), je ruch.
- **Okno s překladem roluje:** dlouhá věta s překladem a slovíčky k výběru se na displej nevešla.
- **Rozbor lekce bez sítě:** displej zhasl hned po hovoru a systém aplikaci na pozadí odpojil od sítě. Během rozboru teď displej nezhasne, rozbor, kterému chyběla síť, se zopakuje po návratu do aplikace a modely bez odpovědi kvůli výpadku nedostanou cooldown.
- **Jeden rozbor lekce najednou:** ruční „Analyzovat“ se sešlo s automatickým opakováním a dva rozbory uložily 12 chyb a 10 kartiček. Druhý rozbor teď počká na výsledek prvního a rozbor, který selže, už nehlásí „Analýza dokončena!“.
- **Znovu analyzovat:** rozebranou lekci jde rozebrat znovu. Nový rozbor nahradí chyby a neprocvičené kartičky předchozího, procvičené kartičky zůstanou.
- **Krátké úlohy opravdu čekají nejvýš 20 s:** úprava z 8. 11. se neuplatnila, protože každý dotaz si nastavil 45 s.

## Úpravy po ručním testu (8. 11. 2026)

Úpravy vzešly z lekcí 23 (Lekce s kartičkami) a 25 (pokec).

- **Lekce podle druhu kartičky:** slovíčko se tutor ptá česky jako kartička, gramatiku uzná vlastními slovy a splnění posoudí rozhodčí lekce (viz [plán výuky](plan-vyuky.md), fáze 2).
- **Podezřele krátký opravný přepis:** flash-lite přepsal 13 s řeči jako „Hm,“. Přepis nejvýš dvou slov z nahrávky delší než 4 s teď zkusí další model a platí, jen když ho nikdo nepřekoná. Značka „(ticho)“ před řečí se zahodí.
- **Úroveň jen z delších lekcí:** odhad úrovně se ukládá a počítá jen z lekce, kde student řekl aspoň 150 slov.
- **Skoro stejné kartičky:** nová kartička nevznikne, když existuje kartička lišící se jen tvarem slova (winterize a winterized, mow the lawn a mowing the lawn, `cardTextKey`).
- **Kratší čekání u krátkých úloh:** příprava tématu čekala na zaseknutý 3.8 Flash 45 s. Krátké úlohy (téma, dril, chat, scénáře, kartičky) teď čekají na jeden model nejvýš 20 s, rozbor lekce dál 45 s.
- **Profil dovedností v Pokroku:** jemnější úroveň se zdůvodněním, chyby na 100 slov, slova na repliku a podíl řeči.
- **Pauza a hned obnovení:** stav se přepnul až po vypnutí mikrofonu, takže druhé rychlé klepnutí pauzu zopakovalo místo obnovení. Teď se stav přepne hned a mikrofon se zapíná a vypíná postupně v pořadí klepnutí.
- **Mikrofon u kartiček:** dvojí rychlé klepnutí nahrálo zlomek vteřiny bez řeči a hodnocení ho uznalo jako správnou odpověď (chybějící skóre znamenalo 0,8). Teď se nahrávka kratší než 0,5 s nebo bez řeči nevyhodnocuje, zastavení počká na zapnutí mikrofonu a bez přepisu nebo skóre je odpověď špatně.

## Úpravy po ručním testu (7. 11. 2026)

Úpravy vzešly z lekce 22 (první test kartiček v hovoru, viz [plán výuky](plan-vyuky.md), fáze 1).

- **Kontext po obnově spojení:** model na repliku neodpověděl a spojení se obnovilo, jenže student mezitím krátce promluvil. Ověření té repliky doběhlo až během obnovy a přepnulo stav z „reconnecting“ na „thinking“, takže agent nové spojení nepovažoval za obnovu a kontext mu neposlal. Tutor pak studenta znovu pozdravil. Obnovu teď agent pozná podle vlastního příznaku, ne podle stavu na displeji.
- **Opravný přepis se při zaseknutí přepne na další model:** jeden model měl na odpověď 20 s, stejně jako celý přepis. Když flash-lite neodpovídal, další model se už nezkusil a uložil se neúplný živý přepis (z 50 s řeči jen „Jak se řekne propojení?“). Teď má každý model 9 s.
- **Opravný přepis začíná flash-lite:** začínal `gemini-3.6-flash`, který má jen 20 požadavků denně. V lekci 22 došel po šesti minutách hovoru a rozbor po lekci pak při přetížení 3.8 Flash skončil na flash-lite, který udělal jednu špatnou kartičku. 3.6 Flash je teď poslední záloha přepisu.

## Úpravy po ručním testu (1. 11. 2026)

Úpravy vzešly z rozboru lekcí 17 a 18. Počet testů vzrostl z 409 na 416.

- **Zaseknutý tutor se vzpamatuje:** v lekci 18 model na repliku studenta neodpověděl. Server dál potvrzoval začátek a konec řeči, ale nepřepisoval ji a neodpovídal. Student se po 4–5 s ticha ozval znovu („Haló?“) a každá další replika vynulovala 11s lhůtu na odpověď. Lhůta tak nikdy nedoběhla a student lekci po minutě ukončil. Teď lhůta běží od první nezodpovězené repliky (viz *Jak funguje Gemini Live Audio Pipeline*, bod 4).
- **Tutor po obnově spojení odpoví:** v lekci 17 se po zaseknutí spojení obnovilo, ale kontext odešel s `turnComplete: false`. Tutor tedy čekal na studenta a student na tutora, dokud po 45 s nezasáhl watchdog. Když poslední replika studenta zůstala bez odpovědi, obnovený kontext teď končí pokynem `LiveTutorPrompts.answerAfterReconnect` a model hned odpovídá.
- **Kontext po každém vynuceném reconnectu:** obnova spojení kvůli limitu tokenů, signálu `goAway` nebo zacyklení na řídicích tokenech kontext hovoru neobnovovala. Nové spojení znalo jen systémový prompt a tutor se v lekci 18 zeptal „Would you like to continue the conversation in English?“. `GeminiLiveClient.forceReconnect` teď agentovi ohlásí výpadek stejně jako spadlé spojení. Agent pak po připojení kontext obnoví a obnovu započítá do „Reconnecty“ v souhrnu lekce (dřív tam byla 0, i když proběhly dvě).
- **Zbytečný druhý reconnect:** počítadlo tokenů se po novém spojení nevynulovalo a `turnComplete` se zpracoval dřív než `usageMetadata` ze stejné zprávy. Agent proto 20 s po první obnově spojení viděl ještě starých 25 701 tokenů a spojení obnovil znovu. Teď se počítadlo s každým spojením nuluje a spotřeba se zpracuje před koncem tahu.

---

## Úpravy po ručním testu (9.–11. 10. 2026)

Úpravy vzešly z rozboru logů hlasových lekcí z telefonu a z gramatického drilu. Počet testů vzrostl z 333 na 405.

- **Ukončení a spuštění lekce se nepřekříží:** start počká na rozběhnuté ukončení, a když lekci během spouštění někdo ukončí, hovor se nespustí. Dřív mohl hovor běžet bez lekce v databázi, takže se přepis neukládal ani nevyhodnotil.
- **Chyba spojení lekci uzavře:** po chybě (např. „Nepodařilo se obnovit spojení“) se lekce uloží a spustí se rozbor. Dřív zůstala otevřená a nevyhodnocená.
- **Ruční detekce řeči místo popostrčení:** po 2 s ticha aplikace dřív posílala prázdný `clientContent` s `turnComplete`. Ten dorazil dřív než přepis studenta a model odpověděl na prázdný tah („Take your time...“, nebo i 16 s mumlání přepsaného jako „...“). Náhrada přes `audioStreamEnd` řeč na serveru často neuzavřela vůbec: ve 14 pobídkách lekce 8 server 5× nereagoval a jednou to skončilo obnovením spojení. Serverová detekce řeči je teď vypnutá a začátek i konec řeči ohlašuje aplikace (viz *Jak funguje Gemini Live Audio Pipeline*, bod 4). Trpělivost učitele teď přímo určuje délku ticha (dřív se čekalo vždy aspoň 2 s).
- **Opravný přepis replik studenta:** viz *Jak funguje Gemini Live Audio Pipeline*, bod 5.
- **Chyby z minulých lekcí:** v promptu tutora byly zapsané jako „Řekl: …“ a tutor je na žádost o další opravy vydával za chyby z právě probíhajícího hovoru. Teď jsou v sekci *CHYBY Z MINULÝCH LEKCÍ* jako „V minulé lekci řekl: …“ a pravidlo *Opravuj jen tento hovor* určuje, že další opravy patří jen k replikám z tohoto hovoru.
- **Repliky bez slov:** tah tutora přepsaný jen jako „...“ se nezobrazí ani neuloží.
- **Pauza:** dokončený tah tutora ani přerušení pauzu nezruší. Zbytek rozpracované odpovědi se během pauzy nepřehraje.
- **Log lekce a nahlášení problému:** viz *Log z telefonu*.
- **Scroll vs. výběr textu tutora:** tah prstem přes text tutora dřív skoro vždy zapnul výběr fráze, protože výběr se zapínal po 8 px do strany nebo po přejetí na sousední slovo, tedy dřív než scroll (18 px). Teď tah vždycky scrolluje. Klepnutí na slovo ho přeloží a frázi označí podržení slova (`kLongPressTimeout`) a tažení. Rozpoznávač je v `tutor_text_selection_recognizer.dart`.
- **Kartička až na přání:** překlad se do kartiček uloží tlačítkem „+ Uložit“, ne hned po otevření. Rovnou se uloží jen slovíčko vybrané z přeložené věty a rozšířená fráze, pokud byla předchozí fráze uložená.
- **Čeština nejde označit:** `tokenizeTutorText` (`tutor_text_tokens.dart`) dělí text na úseky. Každý tučný či kurzivní text a každé uvozovky jsou samostatný úsek, zbytek věty tvoří jeden úsek. Úsek se dvěma českými slovy, nebo s převahou českých slov, je obyčejný text. Anglický příklad v tučném textu nebo v uvozovkách uvnitř české věty jde označit. Tučný text přes víc slov se zobrazí bez hvězdiček.
- **Čistý překlad:** model občas vrátí v překladu zbytek formátování, např. „Jak to, že</code>“. `WordTranslationService.cleanTranslationText` z odpovědi odstraní HTML/XML tagy, markdown a uvozovky. Stejně se vyčistí i starší záznamy v mezipaměti překladů při jejím načtení.
- **Bublina „Tutor vyhodnocuje…“ v drilu** na úzkém displeji (360 dp) přetékala o 24 px. Text se teď zalomí.
- **Rub kartičky:** slovíčko uložené z překladu mělo jako „Nápovědu a vysvětlení“ jen větu tutora („Z věty tutora: …“), a ta se na rubu ukázala ještě jednou. Teď se ukládá bez vysvětlení. Rub ukazuje „Vysvětlení“: krátké české vysvětlení výrazu, které při prvním opakování připraví Gemini (`CardExplanationResolver`) a uloží ho ke kartičce. Stejně se doplní i starší kartičky se zástupným textem. Původní věta zůstává dole a slova z kartičky jsou v ní podtržená (`highlightRanges` v `sentence_highlight.dart` najde celý výraz, nebo jednotlivá slova i v běžných tvarech jako *takes* nebo *taking*).

---

## Úpravy po ručním testu (2. 10. 2026)

Úpravy vzešly z prvního testu na telefonu. Počet testů vzrostl z 321 na 333.

- **Příprava tématu při startu:** `TopicPreparationAgent` se spouštěl dřív, než se z úložiště načetl API klíč. Při startu aplikace proto nikdy nepřipravil téma a v logu bylo „Chybí API klíč, přeskočeno“. Teď `SkeletonScreen` čeká na načtení klíče. Agent si navíc před kontrolou čerstvosti načte uložené téma z databáze, aby zbytečně nevolal Gemini.
- **Kartičky bez proklikávání:** kartička se otočí až po pokusu o odpověď. Odpovědět jde hlasem, napsáním (`AnswerInputBar`), nebo tlačítkem „Nevím – ukázat řešení“. Po „Nevím“ jde dát jen „Znovu“. Napsanou odpověď porovnává `TypedAnswer` přímo v telefonu bez AI (Levenshteinova vzdálenost) a podle shody zvýrazní doporučené hodnocení. Porovnává se jen podle písmen, takže synonymum dostane nízké skóre.
- **Více chyb v jedné větě:** tutor z jedné promluvy vybere nejvýš dvě nejdůležitější chyby a opraví je postupně, vždy jednu za tah a bez další otázky. K tématu se vrátí až potom. Drobnosti nechá na rozbor po lekci.
- **Tutor se neutíná:** rady režiséra, pokyn k odlehčení a tichá změna tématu se dřív posílaly kdykoliv a mohly tutora utnout uprostřed věty. Teď čekají na konec jeho tahu (viz *Jak funguje Gemini Live Audio Pipeline*, bod 5).
- **Přepis v cizím jazyce:** STT Gemini Live občas přepíše anglickou řeč do jiného jazyka (španělštiny, hindštiny…), i když model studentovi rozumí. Je to známá chyba na straně Google. Pro konverzační model se jazyk přepisu nastavit nedá, `languageCodes` podporuje jen `gemini-3.5-transcribe-live`. Bublina proto může ukázat nesmysl. Rozbor lekce takové repliky ignoruje. `MemoryManagerAgent` navíc neuloží chybu, jejíž text obsahuje ¿ ¡ ñ nebo nelatinkové písmo, aby z ní nevznikla kartička.
- **Log do souboru:** ladicí verze zapisuje výstup loggeru `L` i do `logs/latest.log` (viz *Kontrola změn*).

---

## Refaktoring struktury (říjen 2026)

Refaktoring proběhl ve větvi `refactor/structure` ve čtyřech fázích. Schéma databáze ani migrace se neměnily. Počet testů vzrostl z 210 na 321.

- **A, úklid:** z gitu zmizely `.artifacts/`, `.idea/` a dočasné soubory, z `pubspec.yaml` 4 nepoužívané balíčky. Složka `lib/providers/` zanikla a každý provider leží u své třídy.
- **B, Gemini:** čtyři REST služby (batch, TTS, výslovnost, překlad) sdílí `GeminiRestCore`. Všechny prompty jsou v `services/prompt/`.
- **C, databáze:** `SessionRepository` (1360 řádků) je rozdělený na repozitáře lekcí, profilu, scénářů a kartiček. Tvorbu kartiček přes AI dělá `FlashcardGenerationService`.
- **D, obrazovky:** logika obrazovek je v controllerech a části obrazovek ve `widgets/`. Z `VoiceTutorAgent` se vyčlenila detekce řeči, časovače, metriky, analýza přepisu a pokyny během hovoru.

### Změny chování
- **Opravená ztráta kartiček:** deduplikace kartiček při startu aplikace mazala všechny kartičky kromě jedné. Chyba je v kódu od 17. 9. 2026 a je i v `main`. Teď se z kartiček se stejnou anglickou stranou ponechá ta nejlépe naučená a ostatní kartičky zůstanou.
- HTTP 500 od Gemini se všude bere jako přetížení a zkusí se další model. Dřív to platilo jen u překladu.
- Překlad a výslovnost po odmítnutém API klíči (401/403) už nezkoušejí další modely. Uživatel vidí stejnou chybu jako dřív, jen odpadnou zbytečné požadavky.
- Mezi kartičkami k opakování se objeví i ty, které začnou být na řadě, zatímco je obrazovka otevřená.
- Překlad starých zadání kartiček se spustí jen jednou, dřív se mohl spustit dvakrát. Kolečko „Překládám…“ se ukazuje jen u zástupného textu.
- Gramatický dril odroluje dolů i u chybové odpovědi.
- Pole s API klíčem si pamatuje rozepsaný text i po odscrollování.
- Ukončení hlasového tutora zruší všechny časovače. Dřív mohl jeden zůstat běžet.

### Otevřené body a doporučení (stav k 13. 12. 2026, před úklidem)

Aktuální seznam je ve `vyvoj.md`.
1. **Ruční test na zařízení** (oddíl *Kontrola změn*) projít před sloučením do `main`.
2. **`voice_tutor_agent.dart` má k 14. 11. už 2216 řádků** (po opravách z 9.–10. 10. měl 1562). Dalším krokem je vyčlenit do `services/agents/voice_tutor/` spuštění a ukončení lekce (`startSession` má asi 200 řádků, `stopSession` asi 120) a zpracování zvuku z mikrofonu (`_handleIncomingAudioChunk`, `_processAudioChunkForVAD` a časovače, asi 190 řádků). Dělat to až po úspěšném ručním testu. Jde o řízení živého hovoru a reálný zvuk automatické testy nepokryjí.
3. **Další soubory nad 600 řádků.** Rozdělit je, až se na nich bude pracovat:
   - `features/conversation/widgets/word_translation_sheet.dart` (756): překlad, uložení do kartiček a vrácení zpět přesunout ze stavu widgetu do controlleru. Metodu `build` (přes 400 řádků) rozdělit na menší widgety.
   - `services/gemini/gemini_live_client.dart` (737): zpracování zpráv ze serveru (`_handleIncomingMessage`, asi 190 řádků) přesunout do samostatného parseru. Klientovi zůstane připojení, reconnect a odesílání.
4. **Nepoužívaná `features/history/history_screen.dart` (smazáno 17. 11.).** Historie lekcí je v záložce Pokrok. Testy seznamu lekcí ověřují `LessonHistoryTab` (`test/features/progress/lesson_history_tab_test.dart`).
5. **Migrace databáze (zatím odloženo).** Opravy schématu a deduplikace kartiček v `beforeOpen` (`data/database/app_database.dart`) běží při každém startu aplikace. `schemaVersion` je od přidání tabulky `topic_history` (21. 11.) 5, nová tabulka vzniká v `onUpgrade` přes `createAll`. Doporučený postup: opravy z `beforeOpen` přesunout do `onUpgrade` a přidat test migrace na starší databázi. Změna se týká dat uložených v zařízení, proto zatím počkala.
6. **Kartičky smazané chybnou deduplikací se samy nevrátí.** Jejich chyby mají dál příznak `in_flashcard`, takže z nich nové kartičky nevzniknou a detail lekce u nich ukazuje, že už v kartičkách jsou. Příznaky by šlo vynulovat u chyb, ke kterým žádná kartička neexistuje. Tím by se ale vrátily i chyby záměrně vyřazené z generování a chyby, jejichž kartičky byly smazané ručně, proto to zatím neproběhlo.
7. **Zaseknutí modelu na serveru (příčina neznámá, aplikace se vzpamatuje).** Model po replice studenta přestane přepisovat i odpovídat, server jen dál potvrzuje začátek a konec řeči. V lekcích 17 a 18 to log zachytil celé. Aplikace serveru v tu chvíli neposílala nic neobvyklého, příčina je tedy nejspíš v Gemini Live. V lekci 17 se to stalo po třech minutách pauzy, v lekci 18 chvíli po přehrání výslovnosti (to jde přes REST, mimo Live spojení). Aplikace teď spojení obnoví a tutor odpoví (viz *Úpravy po ručním testu (1. 11. 2026)*). Kdyby se zaseknutí opakovalo často, stojí za to zkusit jiný Live model.
8. **Tutor občas pochválí špatně zopakovanou opravu**, např. „I will call.“ místo „I will code.“ → „Exactly!“. Nejspíš studenta špatně slyší. Zatím neřešeno.
9. **Diakritika v cestě k projektu.** Kvůli `Programování` v cestě nefunguje `flutter analyze`, `aapt` vypisuje chyby a AGP potřebuje `android.overridePathCheck=true` v `android/gradle.properties`. Přejmenováním složky na `Programovani` by všechny tyhle obcházky odpadly.
10. **Upgrade AGP a Kotlinu (hotovo).** Projekt je na AGP 9.1.0, Kotlinu 2.4.0 a Gradlu 9.3.1, tedy na verzích ze šablony Flutteru 3.47.5. Příznaky `android.newDsl=false` a `android.builtInKotlin=false` v `android/gradle.properties` zůstaly ze šablony.
11. **Plán vylepšení výuky** (kartičky v hovoru, režim Lekce, gramatický cíl lekce a další): [`docs/plan-vyuky.md`](plan-vyuky.md).
12. **Souvislý hovor: session resumption a komprese kontextu (v kódu 12. 11., první test na telefonu 12. 11., výchozí od 17. 11.).** Dřív byly obě vypnuté kvůli modelu `gemini-3.1-flash-live-preview`: token pro obnovu při reconnectu způsoboval smyčku chyb 1007 a komprese byla v nastavení na špatném místě (v `generationConfig`). Teď jsou za přepínačem „Souvislý hovor“, od 17. 11. je výchozí stav zapnuto. Jak to funguje, je v oddílu *Jak funguje Gemini Live Audio Pipeline*, bod 7.
    - Podle dokumentace Live API (`aistudio.google.com/docs/live-api/session-management` a `aistudio.google.com/api-reference/live`, čteno 11. a 12. 11. 2026): `setup.sessionResumption` má jediné pole `handle`, server posílá `sessionResumptionUpdate` s `newHandle` a `resumable`, token platí 2 hodiny po konci spojení. `setup.contextWindowCompression` má `slidingWindow.targetTokens` a `triggerTokens` (výchozí 80 % kontextu modelu). Bez komprese je zvukové sezení omezené na 15 minut, spojení trvá kolem 10 minut a před koncem server pošle `goAway` s `timeLeft`. Co se stane s neplatným tokenem a jestli to celé platí i pro bezplatnou úroveň, dokumentace neříká.
    - Podle logů lekcí 8–26: spojení se zavřelo 13× (3× kód 1008 pro nečinnost, 2× kód 1002, 8× bez kódu), 5× se obnovilo kvůli 25 tisícům tokenů, 2× proto, že model neodpověděl, a 1× zasáhl watchdog. Zpráva `goAway` nepřišla ani jednou, ani v lekci dlouhé 37 minut. Souvislý hovor míří na těch 13 zavření a na limit tokenů.
    - První test na telefonu (lekce 28): server pole přijal a navázání po pauze funguje. Po výpadku sítě server navázání odmítá, dokud drží staré spojení (viz *Úpravy po lekci 28*). Komprese kontextu zasáhla v lekci 29 (viz tamtéž). Lekce 33 ověřila obojí, co zbývalo: s prahem 16 000 přišlo zkrácení třikrát kolem 20 tisíc tokenů (na 15–16 tisíc) a staré spojení po výpadku sítě server neuvolnil ani za 18 s, takže klient na něj už nečeká (viz *Úpravy po lekci 33*).
    - Pokyn `LiveTutorPrompts.answerAfterResume` neprošel testem promptu (`tool/prompt_eval/`). Je to obdoba `answerAfterReconnect` bez odkazu na shrnutí.
    - Od 17. 11. je souvislý hovor výchozí (dřív uložená volba v Nastavení platí dál). Zbývá zvážit zrušení obnovy spojení při 25 tisících tokenech. V lekci 33 se s kompresí spotřeba k té hranici nepřiblížila (nejvýš 20 450), shrnutí od režiséra zůstává jako záloha.
13. **Stavový automat hovoru a přehrávání logů lekcí.** `VoiceTutorAgent` řídí hovor tuctem příznaků (`_activityOpen`, `_awaitingResponse`, `_reconnectPending`, `_openerDue`…) vedle stavu na displeji a velká část oprav v tomto souboru jsou souběhy a pořadí událostí mezi nimi. Navazuje to na bod 2: místo dělení jen podle délky vytáhnout řízení tahů do automatu v čistém Dartu (události dovnitř, akce ven, bez Riverpodu a bez hodin). Log lekce (`session_<id>.log`) obsahuje čas i všechny události, takže by šel převést na vstup automatu a každá nahlášená lekce by se stala regresním testem.
14. **Release build pro denní používání.** Log do souboru a řádky `[VAD]` a `[DEBUG]` jsou vázané na `kDebugMode`, proto na telefonu běží ladicí verze, která je pomalejší než ostrá. Detekce řeči a časování se tak ladí na jiné rychlosti, než jakou bude mít ostrá verze. Log by šel zapínat nastavením a sdílet z detailu lekce (`share_plus` v projektu je), odpadlo by i stahování přes adb.
15. **Kontroly v CI (hotovo 12. 11., první běh na GitHubu ještě neproběhl).** Pravidla struktury hlídá `test/architecture_test.dart` a `.github/workflows/ci.yml` pouští `dart analyze lib test` a `flutter test` při každém pushi. Do 11. 11. v pracovní větvi jeden test padal, aniž by si toho kdo všiml. Workflow počítá s Flutterem 3.47.5 na Ubuntu; balíček `sqlite3` si tam knihovnu sestavuje sám, takže první běh ukáže, jestli runneru něco nechybí.
16. **Drobnosti z revize 11. 11.:**
    - Kód pro volání funkcí (`toolCall` v `GeminiLiveClient`, `_onToolCall` v agentovi) odstraněn (hotovo 17. 11.).
    - Odchod z aplikace během hovoru ho pozastaví (hotovo 17. 11.).
    - Export zálohy přepsán na zálohovací API SQLite stejně jako obnova (hotovo 17. 11.).
    - Adresa spojení s Gemini Live má klíč dál v parametru `key=` (v logu je maskovaný). Jestli server přijme klíč i v hlavičce, dokumentace neříká.
17. **`gemini-3.8-flash` od 7. 11. neodpovídá (ověřeno 24. 11.).** V logu je od 7. do 14. 11. šestnáct pokusů a neuspěl žádný. Kontrola 24. 11. na Free Tier klíči potvrdila: `gemini-4-neon`, `gemini-4-carbon`, `gemini-4-argon`, `gemini-omni-1.2-flash` a `gemini-3.1-pro-preview` mají na Free Tier `limit: 0` (429); `gemini-4-hydrogen`, `gemini-3.8-flash`, `gemini-3.6-flash`, `gemini-3.1-flash-lite` i `gemma-4-*` vracely 503; spolehlivě na Free Tier odpovídají `gemini-3.5-flash-lite`, `gemini-decision-1` a `gemini-3.8-live`. Zpětné zařazení témat proto od 24. 11. začíná na `flash-lite`. Zbývá případně uložit cooldown přes restart aplikace.
18. **Detekce krátkých odpovědí prakticky nikdy nezasáhne (opraveno 17. 11.).** Podmínka ve `_flushUserTranscript` nyní kontroluje délku skutečné řeči (`utterance.voicedMs >= 3000`) místo `audioMs` (které zahrnovalo i 2 s ticha a úvod z `PreRollBuffer`). Zbývá ověřit chování v praxi na telefonu / testem promptu.
19. **Jednoslovná kartička splněná jiným slovním druhem (hotovo 17. 11.).** Jednoslovné cíle v pokecu se nesplní jen doslovnou shodou, ale ověří je rozhodčí (`LessonCardJudge`) podle významu a slovního druhu.
20. **Detekce opakování tutora zasahuje, i když se tutor opakovat má (hotovo 17. 11.).** `repeatedTurnSimilarity` nyní zasáhne, až když se promluva tutora podobá aspoň dvěma z posledních tří promluv v historii (`minMatches = 2`), tedy až když se tutor opakuje potřetí.
21. **Opravný přepis si z krátkých útržků vymýšlí věty (lekce 36 a 38).** Z 0,2–0,5 s zvuku (začátek repliky, klepnutí na slovo) vznikly čtyřikrát za večer celé česko-anglické věty („I went to the park, ale nevím, jestli will be open.“). Pojistka `fitsVoicedTime` je zatím zahodila, kratší výmysl by ale prošel. Prompt přepisovače upravit a ověřit na nahrávkách, ne naslepo. V lekci 42 (4. 12.) jeden kratší výmysl prošel: z 0,56 s zvuku („¿Qué?“ v živém přepisu) vzniklo „Yes, I can play tennis.“ a zůstalo v historii, kartička z něj nevznikla.
22. **Útržek zvuku před pauzou zůstává rozpracovanou replikou.** Při klepnutí na slovo (překlad pozastaví hovor) mikrofon zachytí krátký zvuk a po obnovení se ověřuje jako replika (lekce 38). Zvážit, jestli při pauze nezahodit repliku kratší než 700 ms, kterou server ještě nedostal.
23. **Evidence témat na telefonu (doladěno 24. 11.).** Backfill v `latest.log` z 24. 11. selhal kvůli 503 na `3.8-flash` / `3.6-flash`, takže `topic_history` byla na telefonu prázdná a plánovač chybně nabízel všechny oblasti jako nové. Od 24. 11. backfill začíná na `flash-lite` a `loadTopicPlan` při prázdné evidenci před dokončeným backfillem vrací prázdný plán. Doplnění ale 24. 11. neproběhlo, protože evidenci mezitím zapsal rozbor lekce 39; opraveno 13. 12. a téhož dne na telefonu doplněno (60 témat z 28 lekcí).
24. **Režisér se ve scénáři zavrtal do drobností a opakoval rady (opraveno 24. 11.).** V lekci 38 režisér poslal 4 téměř stejné rady o jedné drobnosti za sebou, protože neznal své předchozí rady ani kontext scénáře. Od 24. 11. režisér dostává `scenarioContext` i `recentWhispers` a má zakázáno opakovat obměny téže otázky.
25. **Zvuk v pozadí na telefonu (13. 12.).** Vyzkoušet hovor s puštěným rádiem a z logu lekce zjistit, o kolik je rádio tišší než student. Mikrofon má zapnuté automatické zesílení (`autoGain`), které může rádio v pauzách zesílit a rozdíl zmenšit; pak ho zkusit vypnout a znovu ověřit prahy. Když hlasitost nebude stačit, další krok je rozpoznat hlas studenta malým modelem v telefonu.
26. **Prompty po lekci 45 nejsou ověřené testem promptů.** Porovnat starý a nový prompt na `private/lekce45_cases.json`, `private/lekce45_director_cases.json` a na běžné sadě (výchozí běh je potřeba nový, starý je z `gemini-3.8-live`).
