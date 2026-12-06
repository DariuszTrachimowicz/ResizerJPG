# Zmiany

## 2.10.0 - 2026-12-06

- Dwa osobne tryby pracy na gorze panelu: `Seria zdjec` i `Kadrowanie w polu`.
- `Seria zdjec` (domyslny, profil `Makalu Sklep`): wpisany albo zapisany rozmiar nie zmienia juz orientacji. Pole obraca sie do zdjecia, wiec poziome zdjecia dostaja poziomy wynik takze po wpisaniu rozmiaru pionowego. W 2.8.0 i 2.9.0 wpisanie rozmiaru po cichu przelaczalo orientacje na staly rozmiar i caly folder zdjec poziomych wychodzil jako pionowy.
- `Kadrowanie w polu`: pole ma dokladnie wpisany rozmiar i nie obraca sie, a zdjecie ustawia sie w nim recznie. Orientacja i dopasowanie sa w tym trybie ukryte.
- Puste pole w podgladzie jest rysowane tak, jak wpisano, i w serii podaje tez rozmiar dla zdjec o drugiej orientacji. Naglowek podgladu pisze `pole obrocone do zdjecia`, gdy wynik ma zamienione boki.
- Nazwy orientacji: `Pole obraca sie do zdjecia`, `Pole bez obracania`. Dopasowanie `Ustaw w polu` w serii nazywa sie znow `Przytnij`.

## 2.9.0 - 2026-12-06

- Wlasne rozmiary pola mozna zapisac na liscie. `Zapisz rozmiar` dodaje wpisana szerokosc i wysokosc do listy `Rozmiar pola (wyniku)`; zapisane pozycje maja dopisek `(zapisany)` i sa pamietane miedzy uruchomieniami programu.
- Wybranie zapisanego rozmiaru ustawia dokladnie takie pole i wlacza dopasowanie `Ustaw w polu`.
- `Usun z listy` usuwa wybrany zapisany rozmiar. Wbudowanych rozmiarow nie da sie usunac. Pole zostaje takie, jakie bylo.

## 2.8.0 - 2026-12-06

- Wpisana szerokosc i wysokosc to teraz dokladnie pole. Wczesniej przy orientacji automatycznej program ukladal wpisane liczby dluzszym bokiem pod zdjecie, wiec po zmianie szerokosci zmieniala sie wysokosc pola. Wpisanie rozmiaru przelacza orientacje na `Dokladnie wpisany rozmiar`.
- Wpisanie rozmiaru albo wybranie orientacji `Dokladnie wpisany rozmiar` od razu wlacza dopasowanie `Ustaw w polu`, wiec dodane zdjecie laduje w widocznym polu.
- Dopasowanie `Przytnij` nazywa sie teraz `Ustaw w polu`, a orientacje `Automatyczna (pion albo poziom)` i `Dokladnie wpisany rozmiar` (dawniej `Stala`).
- Nad podgladem widac wymiary pola i zdjecia, np. `Pole 1000 x 1920 px | zdjecie 720 x 480 px`.
- Enter w okienku rozmiaru zatwierdza liczbe i nie przenosi sie na liste rozmiarow. Klikniecie zdjecia w podgladzie najpierw zatwierdza wpisywany rozmiar. Przejscie przez okienko bez zmiany liczby niczego nie przestawia.
- Profil `Makalu Sklep` przywraca orientacje automatyczna i dziala jak dotad.

## 2.7.1 - 2026-12-06

- Pole w podgladzie jest wieksze. Puste pole przed dodaniem zdjec zajmuje cale dostepne miejsce (z podpisem pod spodem), a pole przy ustawianiu zdjecia 85 % miejsca zamiast 70 %.

## 2.7.0 - 2026-12-06

- Pole mozna ustawic przed dodaniem zdjec. `Rozmiar pola (wyniku)` z szerokoscia i wysokoscia jest teraz na gorze panelu ustawien, a nie w sekcji `Zaawansowane`. Enter albo wyjscie z okienka zatwierdza wpisany rozmiar.
- Pusty podglad pokazuje pole w proporcjach wyniku razem z jego wymiarami, wiec widac je jeszcze przed dodaniem pierwszego zdjecia.
- Nowa orientacja `Stala (pole sie nie obraca)`: kazde zdjecie, pionowe i poziome, trafia do pola o dokladnie wpisanych wymiarach, w dowolnych proporcjach. Dzieki temu pionowe zdjecie mozna wlozyc w poziome pole i odwrotnie.
- Orientacja `Automatyczna` i profil `Makalu Sklep` dzialaja jak dotad.

## 2.6.0 - 2026-12-06

- Kadrowanie dziala teraz jak ramka w programie graficznym: pole o wymiarach wyniku stoi w miejscu, a zdjecie przesuwa sie i skaluje pod nim. Wczesniej bylo odwrotnie, ramka jezdzila po nieruchomym zdjeciu.
- Wybranie `Przytnij` od razu pokazuje pole ze zdjeciem. Czesc zdjecia poza polem jest przygaszona, biale miejsce w polu to tlo wyniku.
- Zdjecie mozna przesuwac myszka i skalowac kolkiem (wokol kursora), suwakiem albo ciagnac za naroznik lub bok zdjecia.
- Nowe przyciski `Wypelnij pole` i `Zmiesc cale`. Wielkosc ma zakres 10-400 % zamiast 50-400 %, wiec cale pionowe zdjecie miesci sie w poziomym polu i odwrotnie.
- Kolko i ciagniecie za naroznik zatrzymuja sie dokladnie na wielkosci, przy ktorej zdjecie wypelnia pole albo miesci sie w nim cale.
- Zapisane ustawienia zdjec, podglad `Wynik` i eksport dzialaja jak dotad. Bez zmian w trybie `Cale zdjecie`.

## 2.5.0 - 2026-12-06

- Oddalanie w trybie `Przytnij`: przyblizenie ma teraz zakres 50-400 %. Ponizej 100 % ramka jest wieksza niz zdjecie, wiec zdjecie wychodzi mniejsze, a tam, gdzie ramka wystaje poza zdjecie, zostaje biale tlo.
- Ramke mozna wyciagnac poza zdjecie za naroznik lub bok, suwakiem albo kolkiem myszy. Zdjecie przesuwa sie wewnatrz ramki tak samo jak ramka po zdjeciu. W poblizu 100 % ramka zatrzymuje sie na pelnym zdjeciu.
- Podglad oryginalu pomniejsza sie, zeby pokazac cala ramke, a biale pole pokazuje tlo wyniku. Program informuje, ze wokol zdjecia bedzie biale tlo.
- Ramka ciagnieta poza krawedz zdjecia rosnie dalej i przesuwa sie po zdjeciu, zamiast zatrzymywac sie na krawedzi.
- Testy geometrii, eksportu i okna dla przyblizenia 50 %.

## 2.4.0 - 2026-12-06

- Kadrowanie w trybie `Przytnij`: na podgladzie oryginalu jest ramka kadru w proporcjach wyniku. Mozna ja przesuwac myszka i zmieniac jej wielkosc, ciagnac za naroznik lub bok, suwakiem albo kolkiem myszy (przyblizenie 100-400 %).
- `Kadr dla wszystkich zdjec` ustawia polozenie ramki w calej kolejce: srodek, gora, dol, lewa albo prawa strona. Reczny kadr pojedynczego zdjecia ma pierwszenstwo, a `Przywroc` go usuwa.
- Podglad `Wynik` i eksport uzywaja tej samej ramki. Program ostrzega, gdy ramka obejmuje mniej pikseli niz rozmiar wyniku.
- Bez zmian w trybie `Cale zdjecie`, w profilu Makalu Sklep i w poleceniach: przyciecie bez ustawien nadal bierze srodek zdjecia.
- Testy geometrii ramki, eksportu wybranego fragmentu i obslugi przeciagania w oknie.

## 2.3.0 - 2026-12-06

- Pliki zapisuje koder MozJPEG: zapis progresywny, zoptymalizowane tablice i mniejszy plik przy tej samej jakosci. Probkowanie kolorow 2x2 zostaje takie jak w koderze Windows.
- Koder nie wchodzi do paczki ZIP, bo aktualizator przyjmuje stala liste plikow. Program pobiera go raz z repozytorium projektu (plik `vendor/cjpeg.exe` z przypietego commita), sprawdza sume SHA-256 przed uzyciem i trzyma w `%LOCALAPPDATA%\DigitalXperts\ResizerJPG\tools`.
- Bez internetu, przy zlej sumie albo bledzie kodera plik zapisuje koder wbudowany w Windows. Dziennik eksportu podaje nazwe uzytego kodera. `RESIZER_NO_MOZJPEG=1` wylacza MozJPEG.
- Wynik ma dokladnie 72 DPI (albo wartosc ustawiona w programie) i nadal nie zawiera profilu ani metadanych.
- Nota licencyjna MozJPEG w `THIRD-PARTY-NOTICES.txt`. Testy CI pobieraja koder, sprawdzaja sume, zapis progresywny, DPI, naprawe uszkodzonej kopii i powrot do kodera Windows.

## 2.2.3 - 2026-12-06

- Zdjecia z osadzonym profilem RGB innym niz sRGB (np. Adobe RGB, ProPhoto) sa przeliczane do sRGB przy wczytaniu. Wczesniej program przepisywal wartosci pikseli bez konwersji i takie zdjecia wychodzily wyblakle. Zmiana obejmuje eksport, podglad i miniatury.
- Wynik nadal nie zawiera profilu ani metadanych, wiec przegladarki traktuja go jako sRGB. Zdjecia zapisane w sRGB wychodza bez zmian.
- Zdjec CMYK ta poprawka nie obejmuje: Windows przelicza je bez uzycia profilu.
- Test regresji z plikiem Adobe RGB sprawdza kolor wyniku i brak profilu.

## 2.2.2 - 2026-10-01

- Klikany kreator VBS korzysta teraz ze wspolnego kreatora PowerShell: ukryta konsola, oczekiwanie na wynik oraz polskie potwierdzenie lub blad.
- Skrot wskazuje zweryfikowana kopie ICO w pamieci uzytkownika, z SHA256 w nazwie. Nowa zawartosc dostaje nowy klucz pamieci ikon Windows; niezmieniona kopia jest uzywana ponownie.
- Celowane powiadomienie obejmuje kopie ikony i zapisany LNK. Bez usuwania starych ikon, zmian przypiec ani restartowania Eksploratora. Zatwierdzone grafiki pozostaja bez zmian.
- Regresja uruchamia rzeczywisty VBS w izolowanym folderze i sprawdza cache, ponowne wykonanie, parametry skrotu oraz propagacje bledow. Format paczki nadal obejmuje 15 plikow zarzadzanych i manifest.

## 2.2.1 - 2026-10-01

- Osobna ikona programu i skrotu: zdjecie z ukosna dwukierunkowa strzalka na cyjanowym kole, z przezroczystym tlem i siedmioma rozmiarami ICO 16-256 px. Oryginalne logo Digital Xperts w naglowku pozostaje bez zmian.
- Kreator skrotu powiadamia Windows o zmianie konkretnego pliku LNK. Bez globalnego resetowania pamieci ikon ani restartowania Eksploratora.
- Natywne testy ramek ICO, przezroczystosci, wypelnienia, zgodnosci z zatwierdzonym masterem i ponownego tworzenia skrotu. Zachowany format paczki 16 plikow, pomoc i GPLv3.

## 2.2.0 - 2026-10-01

- Pomoc pod ikona znaku zapytania w naglowku: lokalny README otwierany w Notatniku bez blokowania interfejsu. Instrukcje importu, przeciagania, eksportu, podgladu i rozwiazywania problemow.
- Link GPLv3 z informacja o braku gwarancji w stopce; pelny LICENSE otwierany lokalnie. Od tej wersji program na licencji GPL-3.0-only, z oznaczeniami praw autorskich i dostepem do kodu zrodlowego.
- Poprawiona konwersja niezaleznych sciezek SVG Lucide: kompletne X zamykania paneli oraz poprawne ikony pobierania i obrazu. Zachowane zamykanie kliknieciem/Esc i przywracanie fokusu.

## 2.1.0 - 2026-10-01

- Uklad z wybranej makiety: kolejka zdjec po lewej, centralny podglad i filmstrip, ustawienia Makalu Sklep po prawej oraz staly dolny pasek i stopka.
- Konkretne zdjecia zamiast listy zrodel: zwijane grupy folderow, miniatury, checkboxy eksportu, zaznaczanie wszystkich i usuwanie pozycji bez usuwania plikow z dysku.
- Wybor zdjecia do podgladu niezalezny od checkboxa eksportu; filmstrip i strzalki nawigacji obejmuja cala kolejke.
- Podglad Wynik z finalnego JPG generowanego tym samym silnikiem co eksport, w dokladnych wymiarach, orientacji, dopasowaniu, jakosci i DPI. Oryginal uwzglednia EXIF i ma maksymalnie 2048 px na dluzszym boku.
- Zoom 100-400% wzgledem dopasowania do obszaru podgladu: 100% to dopasowanie, nie 1:1. Suwak, przyciski, Ctrl + kolko myszy i przywracanie dopasowania.
- Skanowanie, miniatury, podglad i eksport w tle. Suwak jakosci odswieza podglad podczas zmiany z opoznieniem 120 ms; nieaktualne wyniki sa pomijane.
- Kooperacyjne zatrzymanie skanowania i eksportu; biezace zdjecie konczy przetwarzanie przed zatrzymaniem. Zamkniecie okna podczas pracy czeka na jej zakonczenie.
- Eksport tylko zaznaczonych zdjec, liczniki, postep i dziennik; wybor folderu wynikowego z menu przy wielu folderach. Zachowane ustawienia Makalu, ochrona oryginalow i aktualizacje GitHub.
- Dopasowanie podgladu po zmniejszeniu okna; obsluga fokusu podgladu i blednych pol, kopiowalne sciezki, trwaly stan zatrzymywania oraz ponowne dodawanie usunietych pozycji kolejki.

## 2.0.0 - 2026-10-01

- Nowy interfejs WPF i domyslny profil Makalu Sklep.
- Logo Digital Xperts, ikona programu, link d-x.pl i wersja w stopce.
- Podglad oryginalu/wyniku i nawigacja po zdjeciach w folderze.
- GitHub Releases: sprawdzanie w tle, pobranie i instalacja aktualizacji.
- SHA-256 paczki i plikow, kontrola ZIP, kopia poprzedniej wersji i przywracanie przy bledzie kopiowania.
- Zachowane 1920 x 2880 / 2880 x 1920, JPG 85, 72 DPI, folder resize i suffix _R.
