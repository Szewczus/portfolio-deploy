# portfolio-deploy
1.1. Zainstaluj Helma i otwórz nowy terminal:
winget install Helm.Helm
1.2. Utwórz trzy pliki w portfolio_deploy/helm/portfolio:
winget install Helm.Helm
1.3. Podejrzyj wynik, jeszcze bez instalowania
helm lint helm/portfolio
helm template portfolio helm/portfolio

1.4. Zainstaluj i sprawdź:
helm upgrade --install portfolio helm/portfolio -n portfolio --create-namespace
kubectl get pods -n portfolio
-n portfolio to osobna przestrzeń nazw (namespace). W tym klastrze masz już inne projekty, np. redis-example i postgres, więc portfolio się z nimi nie pomiesza.

1.5. Otwórz stronę, gdy pod ma 1/1 Running:
kubectl port-forward -n portfolio deployment/portfolio-frontend 8081:80
Wejdź na http://localhost:8081. Dane z API się nie wczytają, bo backend dodamy później.

1.6. Zobacz, co daje Helm. Zatrzymaj podgląd (Ctrl+C), zmień w values.yaml replicas: 1 na 2 i uruchom:
helm upgrade --install portfolio helm/portfolio -n portfolio
kubectl get pods -n portfolio
helm rollback portfolio 1 -n portfolio
Najpierw zobaczysz dwa pody, a po cofnięciu znów jeden. Plik values.yaml się nie cofa, więc przywróć w nim 1 ręcznie.

start.ps1 uruchamiaj teraz tylko do startu klastra i ładowania obrazu. Linię kubectl apply usuń, bo instalacją zajmuje się Helm.

Wklej mi wynik kubectl get pods -n portfolio. Następny krok to Service.

![img.png](img.png)


Krok 2: Service, czyli stały adres frontendu

Nazwa poda (portfolio-frontend-57db7d9565-sp59d) zmieni się przy każdym odtworzeniu. Service daje stałą nazwę portfolio-frontend, pod którą zawsze znajdziesz frontend. W kroku 5 skorzysta z niej Ingress.

2.1. Dopisz na końcu templates/frontend.yaml, razem z linią ---, która oddziela dwa zasoby w jednym pliku:
---
apiVersion: v1
kind: Service
metadata:
name: {{ .Release.Name }}-frontend
spec:
selector:
app: frontend
ports:
- port: 80
targetPort: 80
- selector: do których podów kierować ruch. Musi być taki sam jak etykieta app: frontend w Deploymencie.
- port: port, pod którym Service jest dostępny w klastrze.
- targetPort: port kontenera, na którym słucha nginx.

2.2. Podejrzyj, zaktualizuj i sprawdź:
helm template portfolio helm/portfolio
helm upgrade --install portfolio helm/portfolio -n portfolio
kubectl get svc,endpointslices -n portfolio
Spodziewany wynik:
- Service portfolio-frontend typu ClusterIP, czyli dostępny tylko wewnątrz klastra.
- EndpointSlice, w kolumnie ENDPOINTS adres IP Twojego poda, np. 10.244.0.60. To znak, że Service go znalazł. Jeśli jest tam <unset>, selector nie pasuje do etykiety.

2.3. Otwórz stronę przez Service:
kubectl port-forward -n portfolio service/portfolio-frontend 8081:80
Wejdź na http://localhost:8081.

2.4. Sprawdź, że adres jest stały. Zatrzymaj podgląd (Ctrl+C) i usuń pod:
kubectl delete pod -n portfolio portfolio-frontend-57db7d9565-sp59d
kubectl get pods,endpointslices -n portfolio
Powstanie nowy pod z inną nazwą i innym IP, a Service sam podmieni adres w ENDPOINTS. Nazwa portfolio-frontend zostaje ta sama.

---------------
Krok 3: baza danych

Potrzebne są trzy zasoby:
- Secret z hasłem do bazy
- StatefulSet, czyli PostgreSQL z własnym dyskiem
- Service, czyli stały adres portfolio-db, z którego skorzysta backend

3.1. Hasło trzymaj poza repozytorium. Utwórz helm/portfolio/values-local.yaml:
secrets:
dbPassword: wymysl-haslo
Git już ten plik ignoruje, bo values-local.yaml jest w .gitignore.

3.2. Dopisz do values.yaml:
postgres:
image: postgres:18-alpine
storage: 1Gi

secrets:
dbPassword: ""
Puste hasło to tylko domyślna wartość, prawdziwe weźmie z values-local.yaml.

3.3. Utwórz templates/secret.yaml:
apiVersion: v1
kind: Secret
metadata:
name: {{ .Release.Name }}-secrets
type: Opaque
stringData:
DB_PASSWORD: {{ required "Ustaw secrets.dbPassword w values-local.yaml" .Values.secrets.dbPassword | quote }}
- required: gdy hasła brak, instalacja się nie uda i pokaże ten komunikat.
- quote: otacza hasło cudzysłowem, żeby znaki specjalne nie popsuły YAML-a.
- stringData: wpisujesz zwykły tekst, a Kubernetes sam zapisze go w base64.

3.4. Utwórz templates/postgres.yaml:
apiVersion: apps/v1
kind: StatefulSet
metadata:
name: {{ .Release.Name }}-db
spec:
serviceName: {{ .Release.Name }}-db
replicas: 1
selector:
matchLabels:
app: db
template:
metadata:
labels:
app: db
spec:
containers:
- name: postgres
image: {{ .Values.postgres.image }}
ports:
- containerPort: 5432
env:
- name: POSTGRES_DB
value: portfolio
- name: POSTGRES_USER
value: postgres
- name: POSTGRES_PASSWORD
valueFrom:
secretKeyRef:
name: {{ .Release.Name }}-secrets
key: DB_PASSWORD
volumeMounts:
- name: data
mountPath: /var/lib/postgresql
volumeClaimTemplates:
- metadata:
name: data
spec:
accessModes: [ReadWriteOnce]
resources:
requests:
storage: {{ .Values.postgres.storage }}
---
apiVersion: v1
kind: Service
metadata:
name: {{ .Release.Name }}-db
spec:
clusterIP: None
selector:
app: db
ports:
- port: 5432
Nowości w porównaniu z frontendem:
- secretKeyRef: hasło trafia do zmiennej środowiskowej prosto z Secreta. W YAML-u Deploymentu go nie widać.
- volumeClaimTemplates: StatefulSet tworzy dla bazy dysk 1 GB, który przetrwa usunięcie poda.
- mountPath: tu PostgreSQL 18 trzyma swoje dane.
- clusterIP: None: tak zwany headless Service. Nazwa portfolio-db wskazuje prosto na pod, czego wymaga StatefulSet.

3.5. Sprawdź i zainstaluj. Od teraz zawsze dodawaj -f z plikiem z hasłem:
helm template portfolio helm/portfolio -f helm/portfolio/values-local.yaml
helm upgrade --install portfolio helm/portfolio -n portfolio -f helm/portfolio/values-local.yaml
kubectl get pods,pvc -n portfolio
Pierwszy start może potrwać chwilę, bo minikube pobiera obraz PostgreSQL. Czekasz na portfolio-db-0 z 1/1 Running. pvc pokaże dysk data-portfolio-db-0 ze statusem Bound.
![img_1.png](img_1.png)
3.6. Sprawdź, czy dane przetrwają usunięcie poda. Utwórz tabelę, usuń pod i sprawdź, czy tabela została:
kubectl exec -n portfolio portfolio-db-0 -- psql -U postgres -d portfolio -c "CREATE TABLE test (id int);"
str czy dziala
kubectl port-forward -n portfolio statefulset/portfolio-db 5433:5432
polacz sie z baza:
- Host: localhost
- Port: 5433
- User: postgres
- Password: hasło z values-local.yaml
- Database: portfolio
- ---
kubectl delete pod -n portfolio portfolio-db-0
kubectl get pods -n portfolio
kubectl exec -n portfolio portfolio-db-0 -- psql -U postgres -d portfolio -c "\dt"
![img_2.png](img_2.png)
Ostatnie polecenie uruchom, gdy nowy portfolio-db-0 będzie 1/1 Running. Nowy pod ma tę samą nazwę (to cecha StatefulSetu) i ten sam dysk, więc tabela test nadal tam będzie. Na koniec ją usuń, żeby nie przeszkadzała backendowi:
kubectl exec -n portfolio portfolio-db-0 -- psql -U postgres -d portfolio -c "DROP TABLE test;"

Wklej mi wynik kubectl get pods,pvc -n portfolio, a w razie błędu też kubectl describe pod -n portfolio portfolio-db-0. Następny będzie backend.
-----

Krok 4: backend

Backend połączy się z bazą po nazwie portfolio-db, a frontend z backendem po nazwie portfolio-backend.

4.1. Załaduj obraz backendu do minikube:
minikube image load portfolio-backend:latest
Dopisz to polecenie też do start.ps1.

4.2. Dopisz do values.yaml:
backend:
image: portfolio-backend:latest
replicas: 1

4.3. Utwórz templates/configmap.yaml, czyli zwykłe ustawienia bez haseł:
apiVersion: v1
kind: ConfigMap
metadata:
name: {{ .Release.Name }}-backend
data:
DB_URL: jdbc:postgresql://{{ .Release.Name }}-db:5432/portfolio
DB_USERNAME: postgres
Nazwy zmiennych muszą być takie, jakich oczekuje backend. Są w jego application.yml, np. url: ${DB_URL:...}.

4.4. Utwórz templates/backend.yaml:
apiVersion: apps/v1
kind: Deployment
metadata:
name: {{ .Release.Name }}-backend
spec:
replicas: {{ .Values.backend.replicas }}
selector:
matchLabels:
app: backend
template:
metadata:
labels:
app: backend
spec:
containers:
- name: backend
image: {{ .Values.backend.image }}
imagePullPolicy: IfNotPresent
ports:
- containerPort: 8080
envFrom:
- configMapRef:
name: {{ .Release.Name }}-backend
env:
- name: DB_PASSWORD
valueFrom:
secretKeyRef:
name: {{ .Release.Name }}-secrets
key: DB_PASSWORD
startupProbe:
httpGet:
path: /api/health
port: 8080
periodSeconds: 2
failureThreshold: 60
readinessProbe:
httpGet:
path: /api/health
port: 8080
---
apiVersion: v1
kind: Service
metadata:
name: {{ .Release.Name }}-backend
spec:
selector:
app: backend
ports:
- port: 8080
targetPort: 8080
Nowości:
- envFrom + configMapRef: wszystkie wpisy z ConfigMapy stają się zmiennymi środowiskowymi.
- secretKeyRef: hasło trafia do zmiennej prosto z Secreta, tak samo jak przy bazie.
- startupProbe: daje Springowi do 2 minut na start (60 prób co 2 sekundy). Bez niego Kubernetes mógłby uznać backend za zepsuty, zanim ten wystartuje.
- readinessProbe: Service kieruje ruch do poda dopiero wtedy, gdy /api/health odpowiada.

4.5. Połącz frontend z backendem. W templates/frontend.yaml zmień tymczasowy adres:
- name: BACKEND_URL
value: http://{{ .Release.Name }}-backend:8080

4.6. Zainstaluj i sprawdź:
helm upgrade --install portfolio helm/portfolio -n portfolio -f helm/portfolio/values-local.yaml
kubectl get pods -n portfolio
kubectl logs -n portfolio deployment/portfolio-backend
W logach szukaj Started PortfolioApplication. Flyway sam założy tabele w pustej bazie. Gdy wszystkie pody mają 1/1 Running, otwórz stronę:
kubectl port-forward -n portfolio service/portfolio-frontend 8081:80
Na http://localhost:8081 sekcje strony powinny się teraz wczytać.

4.7. Sprawdź całą drogę: wyślij wiadomość z formularza kontaktowego, a potem w IntelliJ (przez tunel na 5433) zajrzyj do tabeli contact. Wiadomość powinna tam być.

Maile nie zostaną wysłane, bo w klastrze nie ma serwera pocztowego. Wiadomość i tak zapisze się w bazie, a w logach backendu zobaczysz błąd wysyłki. To normalne, zajmiemy się tym później.

Wklej mi wynik kubectl get pods -n portfolio, a w razie problemów także logi backendu.


---
powershell -ExecutionPolicy Bypass -File C:\Users\ewus9\IdeaProjects\PORTFOLIO\portfolio_deploy\deploy.ps1 -> uruchimienie całościowego skryptu

Krok 5: Ingress, czyli adres http://portfolio.local

Ingress przyjmuje ruch z zewnątrz i kieruje go według ścieżki:
http://portfolio.local/      → Service portfolio-frontend
http://portfolio.local/api/… → Service portfolio-backend

5.1. Włącz Ingress Controller w minikube. To program, który czyta reguły Ingressu i faktycznie przekazuje ruch. Bez niego Ingress nic nie robi.
minikube addons enable ingress
kubectl get pods -n ingress-nginx
Poczekaj, aż pod ingress-nginx-controller-... będzie 1/1 Running.

5.2. Dopisz do values.yaml:
ingress:
host: portfolio.local

5.3. Utwórz templates/ingress.yaml:
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
name: "{{ .Release.Name }}"
spec:
ingressClassName: nginx
rules:
- host: "{{ .Values.ingress.host }}"
http:
paths:
- path: /api
pathType: Prefix
backend:
service:
name: "{{ .Release.Name }}-backend"
port:
number: 8080
- path: /
pathType: Prefix
backend:
service:
name: "{{ .Release.Name }}-frontend"
port:
number: 80
- ingressClassName: nginx: który Ingress Controller ma obsłużyć te reguły. W minikube to nginx.
- host: Ingress reaguje tylko na zapytania z tą nazwą domeny.
- pathType: Prefix: /api pasuje też do /api/skills czy /api/contact. Przy kilku pasujących ścieżkach wygrywa dłuższa, więc /api/... trafi do backendu, a reszta do frontendu.
- port.number: port Service'u, a nie kontenera.

5.4. Wdróż:
powershell -ExecutionPolicy Bypass -File C:\Users\ewus9\IdeaProjects\PORTFOLIO\portfolio_deploy\deploy.ps1
kubectl get ingress -n portfolio

5.5. Skieruj portfolio.local na swój komputer. Otwórz Notatnik jako administrator, wczytaj C:\Windows\System32\drivers\etc\hosts i dopisz na końcu:
127.0.0.1 portfolio.local
portfolio.local nie jest prawdziwą domeną w internecie. Ten wpis mówi Windowsowi, że ta nazwa to Twój komputer.

5.6. Otwórz tunel do minikube w osobnym oknie PowerShell i zostaw go włączonego:
minikube tunnel
Minikube działa w Dockerze, więc na Windowsie potrzebuje tunelu, żeby port 80 był dostępny na Twoim komputerze. Może poprosić o hasło administratora, bo port 80 jest zastrzeżony.

5.7. Sprawdź:
- http://portfolio.local: strona z wczytanymi sekcjami
- http://portfolio.local/api/skills: JSON prosto z backendu, przez Ingress

Plan kroku 6

┌──────┬────────────────────────────────────────────────┬─────────────────────────────────────────────────────────────────────────────────────────────────────┐
│ Krok │                       Co                       │                                                Po co                                                │
├──────┼────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ 6.1  │ uporządkować Chart.yaml i values.yaml          │ czytelność, opis i wartości w jednym miejscu                                                        │
├──────┼────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ 6.2  │ dodać _helpers.tpl ze standardowymi etykietami │ etykiety app: backend mogą się pomieszać z innymi aplikacjami; standard Kubernetesa wygląda inaczej │
├──────┼────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ 6.3  │ dodać checksum/config w backendzie             │ zmiana w ConfigMapie sama zrestartuje backend                                                       │
├──────┼────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ 6.4  │ dodać resources (limity CPU i RAM)             │ jedna aplikacja nie zje całego klastra                                                              │
├──────┼────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ 6.5  │ dodać NOTES.txt                                │ po deployu Helm wypisze, gdzie jest strona                                                          │
└──────┴────────────────────────────────────────────────┴─────────────────────────────────────────────────────────────────────────────────────────────────────┘

Robimy po kolei, zaczynając od 6.1.

6.1 Chart.yaml i values.yaml

Problem w values.yaml: masz w nim ---. Ten znak rozdziela obiekty Kubernetesa w plikach z templates/. W values.yaml nie ma do tego powodu: to jeden słownik ustawień. Dziś działa, ale może zmylić inne narzędzia albo inną osobę czytającą plik. Usuń te znaki.

Chart.yaml. Dopisz opis i wersję aplikacji:
apiVersion: v2
name: portfolio
description: Portfolio - frontend (React), backend (Spring Boot), PostgreSQL
type: application
version: 0.1.0        # wersja chartu: zmieniasz, gdy zmieniasz pliki w helm/
appVersion: "1.0.0"   # wersja aplikacji: tylko informacja, widać ją w helm list

values.yaml. Ułóż ustawienia w kolejności, w jakiej ruch płynie przez aplikację, i dodaj komentarze:
# Domena, pod którą widać stronę (Ingress)
ingress:
host: portfolio.local

frontend:
image: portfolio-frontend:latest   # deploy.ps1 podmienia przez --set
replicas: 1

backend:
image: portfolio-backend:latest    # deploy.ps1 podmienia przez --set
replicas: 1

postgres:
image: postgres:18-alpine
storage: 1Gi

# Testowa skrzynka pocztowa; na produkcji: false i prawdziwy serwer SMTP
mailpit:
enabled: true

# Hasła: NIE wpisuj tutaj, tylko w values-local.yaml (jest w .gitignore)
secrets:
dbPassword: ""

Komentarze w values.yaml to w praktyce dokumentacja chartu. Ktoś, kto instaluje chart, czyta właśnie ten plik, żeby wiedzieć, co może ustawić.

Sprawdzenie:
cd C:\Users\ewus9\IdeaProjects\PORTFOLIO\portfolio_deploy
helm lint helm/portfolio -f helm/portfolio/values-local.yaml
.\deploy.ps1
helm lint powinien zgłosić tylko icon is recommended. Po deployu zrób helm list -n portfolio: w kolumnie APP VERSION zobaczysz 1.0.0.

kubectl logs -n portfolio deployment/portfolio-backend -> spr logi


---
6.2 Standardowe etykiety (_helpers.tpl)

Problem

Teraz masz etykiety typu app: backend. Mają dwie wady:
- Mogą się zderzyć. Jeśli w tym samym namespace zainstalujesz drugi release, np. helm install portfolio-test ..., oba Deploymenty będą miały app: backend. Service jednego release'u zacznie wtedy kierować ruch także do podów drugiego.
- Są niestandardowe. Kubernetes ma zalecane etykiety app.kubernetes.io/.... Rozumieją je narzędzia takie jak Lens, k9s, ArgoCD czy Grafana, które według nich grupują obiekty.

Etykiety powtarzają się w każdym pliku, więc definiuje się je raz, w pliku pomocniczym.

Krok 1: utwórz templates/_helpers.tpl

{{/*
Etykiety do wybierania podów (selector).
Po utworzeniu Deploymentu NIE DA SIĘ ich zmienić, dlatego są tylko te, które nigdy się nie zmieniają.
Użycie: include "portfolio.selectorLabels" (dict "root" . "component" "backend")
*/}}
{{- define "portfolio.selectorLabels" -}}
app.kubernetes.io/name: {{ .root.Chart.Name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{/*
Pełne etykiety na każdym obiekcie: selector + informacje dodatkowe.
*/}}
{{- define "portfolio.labels" -}}
{{ include "portfolio.selectorLabels" . }}
app.kubernetes.io/version: {{ .root.Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ .root.Chart.Name }}-{{ .root.Chart.Version }}
{{- end }}

Co tu jest nowego:

┌───────────────────────────┬────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│          Element          │                                                         Znaczenie                                                          │
├───────────────────────────┼────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ _ na początku nazwy pliku │ Helm nie robi z tego pliku obiektu Kubernetesa, tylko wczytuje z niego definicje                                           │
├───────────────────────────┼────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ {{/* ... */}}             │ komentarz w szablonie; nie trafia do wyniku                                                                                │
├───────────────────────────┼────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ define "nazwa" ... end    │ definicja kawałka tekstu do wielokrotnego użytku, coś jak funkcja                                                          │
├───────────────────────────┼────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ .root i .component        │ dane przekazane przy wywołaniu: .root to cały kontekst (.Release, .Chart, .Values), a .component to nazwa części aplikacji │
├───────────────────────────┼────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ .Release.Service          │ zawsze Helm; informuje, kto zarządza obiektem                                                                              │
├───────────────────────────┼────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ .Chart.AppVersion         │ 1.0.0 z Twojego Chart.yaml                                                                                                 │
└───────────────────────────┴────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┘

Dlaczego w selektorze są tylko trzy etykiety: version zmienia się przy każdym wydaniu. Gdyby była w selektorze, każda zmiana wersji psułaby Deployment, bo selektora nie można zmieniać.

Krok 2: użyj etykiet w backend.yaml

Elementy tego wywołania:

┌───────────────────────────────────────┬─────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│                Element                │                                                Znaczenie                                                │
├───────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ include "portfolio.labels"            │ wstaw kawałek zdefiniowany w _helpers.tpl                                                               │
├───────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ (dict "root" . "component" "backend") │ zbuduj słownik {root: cały kontekst, component: "backend"} i przekaż go do szablonu; . to cały kontekst │
├───────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ | nindent 4                           │ dodaj nową linię i wcięcie 4 spacji przed każdą linią; liczba musi pasować do miejsca w pliku           │
├───────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ {{-                                   │ usuń spacje i enter przed znacznikiem, żeby nie było pustej linii (nindent sam dodaje nową linię)       │
└───────────────────────────────────────┴─────────────────────────────────────────────────────────────────────────────────────────────────────────┘

Wcięcia: pod metadata.labels jest 4, pod selector.matchLabels jest 6, a pod template.metadata.labels jest 8. Pomyłka o jedną spację wywoła błąd YAML.

Krok 3: to samo w pozostałych plikach

┌────────────────┬───────────┬─────────────────────────────────────────────┐
│      Plik      │ component │                 Co zmienić                  │
├────────────────┼───────────┼─────────────────────────────────────────────┤
│ frontend.yaml  │ frontend  │ tak samo jak backend: Deployment i Service  │
├────────────────┼───────────┼─────────────────────────────────────────────┤
│ mailpit.yaml   │ mailpit   │ tak samo: Deployment i Service              │
├────────────────┼───────────┼─────────────────────────────────────────────┤
│ postgres.yaml  │ db        │ StatefulSet (selector i template) i Service │
├────────────────┼───────────┼─────────────────────────────────────────────┤
│ configmap.yaml │ backend   │ tylko metadata.labels                       │
├────────────────┼───────────┼─────────────────────────────────────────────┤
│ secret.yaml    │ secrets   │ tylko metadata.labels                       │
├────────────────┼───────────┼─────────────────────────────────────────────┤
│ ingress.yaml   │ ingress   │ tylko metadata.labels                       │
└────────────────┴───────────┴─────────────────────────────────────────────┘

Wszędzie usuń stare app: .... W ConfigMapie, Secrecie i Ingressie nie ma selektora, więc dochodzą tylko labels.

Uwaga na IntelliJ: nie formatuj tych plików automatycznie (Ctrl+Alt+L), bo znów porozdziela {{ na { {.

Krok 4: sprawdź, zanim wdrożysz

helm lint helm/portfolio -f helm/portfolio/values-local.yaml
helm template portfolio helm/portfolio -f helm/portfolio/values-local.yaml --show-only templates/backend.yaml
--show-only wypisuje tylko jeden plik, a nie wszystkie, łącznie z Secretem. Sprawdź, czy etykiety mają właściwe wcięcia.

Krok 5: wdrożenie. Tu pojawi się przeszkoda

Jeśli uruchomisz teraz deploy.ps1, Helm zgłosi błąd:
spec.selector: Invalid value: ...: field is immutable
Selektora w Deploymencie i StatefulSecie nie można zmienić po utworzeniu. Kubernetes broni się w ten sposób przed sytuacją, w której Deployment „zgubi” własne pody. Trzeba je usunąć i utworzyć od nowa:

kubectl delete deployment portfolio-frontend portfolio-backend portfolio-mailpit -n portfolio
kubectl delete statefulset portfolio-db -n portfolio
.\deploy.ps1

Czy stracisz dane z bazy? Nie. Usunięcie StatefulSeta nie usuwa PVC data-portfolio-db-0. Nowy StatefulSet o tej samej nazwie znajdzie stary dysk i się do niego podłączy. Po deployu możesz to sprawdzić:
kubectl exec -n portfolio portfolio-db-0 -- psql -U postgres -d portfolio -c "SELECT id FROM contact;"

Wiadomości powinny nadal tam być.

Dlatego w firmach ustala się etykiety na samym początku projektu. Na produkcji takie usunięcie oznacza krótką przerwę w działaniu strony. U Ciebie lokalnie to nie problem.

Na koniec zobacz efekt:
kubectl get pods -n portfolio --show-labels
kubectl get pods -n portfolio -l app.kubernetes.io/component=backend
Drugie polecenie pokazuje, do czego służą etykiety: wybierasz tylko pody backendu. Etykietami posługują się też Service i inne narzędzia.
----


Krok 6.2 jest skończony. Każdy pod ma teraz 6 etykiet z Twojego chartu.

Dodatkowe etykiety, takie jak pod-template-hash, controller-revision-hash czy statefulset.kubernetes.io/pod-name, dokłada sam Kubernetes. Służą mu do rozróżniania wersji podów i nie trzeba ich nigdzie wpisywać.

Na wszelki wypadek sprawdź, czy dane w bazie przetrwały usunięcie StatefulSeta:
kubectl exec -n portfolio portfolio-db-0 -- psql -U postgres -d portfolio -c "SELECT id FROM contact;"

6.3 Restart backendu po zmianie konfiguracji (checksum)

Problem

Backend czyta ConfigMap i Secret tylko przy starcie poda (envFrom, secretKeyRef). Jeśli zmienisz np. MAIL_HOST w ConfigMapie i zrobisz helm upgrade:
- ConfigMap w klastrze się zmieni,
- ale opis Deploymentu się nie zmieni, więc Kubernetes uzna, że nie ma powodu restartować podów,
- a backend dalej będzie działał ze starymi wartościami, dopóki ktoś go ręcznie nie zrestartuje.

Na razie tego nie widać, bo deploy.ps1 przy każdym uruchomieniu daje nowy tag obrazu i to wymusza restart. Problem pojawi się, gdy zmienisz tylko wartości, a obraz zostanie ten sam. Tak jest np. na produkcji, gdzie zmienia się hasło do maila bez nowej wersji kodu.

Rozwiązanie

W szablonie poda dodaje się adnotację z „odciskiem palca” (sumą kontrolną SHA-256) ConfigMapy i Secretu. Gdy zmieni się treść któregoś z nich, zmieni się suma, a więc i opis poda. Kubernetes zrobi wtedy restart sam.

W backend.yaml, w template.metadata, dodaj annotations pod labels:

template:
metadata:
labels:
{{- include "portfolio.labels" (dict "root" . "component" "backend") | nindent 8 }}
annotations:
checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
checksum/secret: {{ include (print $.Template.BasePath "/secret.yaml") . | sha256sum }}
spec:

Co oznaczają poszczególne części:

┌─────────────────────────────┬──────────────────────────────────────────────────────────────────────────────────────────────────┐
│          Fragment           │                                            Znaczenie                                             │
├─────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────┤
│ annotations                 │ jak etykiety, ale tylko informacyjne; nie służą do wybierania obiektów (selektory ich nie widzą) │
├─────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────┤
│ checksum/config             │ dowolna nazwa adnotacji; ta jest przyjętym zwyczajem w chartach Helma                            │
├─────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────┤
│ $.Template.BasePath         │ ścieżka do folderu templates w Twoim chartcie                                                    │
├─────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────┤
│ print ... "/configmap.yaml" │ skleja ścieżkę: .../templates/configmap.yaml                                                     │
├─────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────┤
│ include (...) .             │ renderuje cały plik configmap.yaml z bieżącymi wartościami                                       │
├─────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────┤
│ | sha256sum                 │ zamienia wynik na 64-znakowy skrót; inna treść daje inny skrót                                   │
└─────────────────────────────┴──────────────────────────────────────────────────────────────────────────────────────────────────┘

Wpisujemy skrót, a nie samą treść, z dwóch powodów: adnotacja z całym Secretem pokazywałaby hasło w opisie Deploymentu, a skrót niczego nie zdradza. Poza tym skrót jest krótki i ma zawsze tę samą długość.

Bazie danych tego nie dodajemy. PostgreSQL czyta POSTGRES_PASSWORD tylko przy pierwszym uruchomieniu, gdy tworzy pustą bazę. Restart po zmianie hasła nic by nie dał, bo hasło trzeba wtedy zmienić w samej bazie przez SQL. W razie potrzeby pokażę Ci, jak to zrobić.

Sprawdzenie

helm lint helm/portfolio -f helm/portfolio/values-local.yaml
.\deploy.ps1
kubectl get deploy portfolio-backend -n portfolio -o jsonpath="{.spec.template.metadata.annotations}"
Ostatnie polecenie powinno pokazać coś takiego:
{"checksum/config":"3f2a9c...","checksum/secret":"b71e04..."}

-o jsonpath=... wybiera z opisu obiektu tylko jeden fragment, a nie cały YAML.

Tym razem nie trzeba niczego usuwać: adnotacje, w przeciwieństwie do selektora, można zmieniać.

6.4 Limity zasobów (resources)

Problem

Teraz żaden pod nie ma określone, ile CPU i pamięci potrzebuje ani ile mu wolno zużyć. Powoduje to dwa kłopoty:
- Kubernetes nie wie, gdzie zmieścić pod. Na jednym węźle (minikube) to nieistotne. W klastrze z kilkoma serwerami Kubernetes rozmieszcza pody właśnie według ich deklaracji.
- Jedna aplikacja może zjeść wszystko. Jeśli backend ma wyciek pamięci, zabierze ją bazie i Twoim innym projektom w minikube.

Dwie wartości

┌──────────────────────────┬────────────────────────────────────────────┬───────────────────────────────────────────────┐
│                          │                  requests                  │                    limits                     │
├──────────────────────────┼────────────────────────────────────────────┼───────────────────────────────────────────────┤
│ Znaczenie                │ „tyle potrzebuję”: gwarantowane minimum    │ „więcej nie wolno”: twardy sufit              │
├──────────────────────────┼────────────────────────────────────────────┼───────────────────────────────────────────────┤
│ Do czego służy           │ Kubernetes rezerwuje tyle miejsca na węźle │ ochrona przed zjedzeniem wszystkiego          │
├──────────────────────────┼────────────────────────────────────────────┼───────────────────────────────────────────────┤
│ Po przekroczeniu pamięci │ –                                          │ pod jest zabijany: status OOMKilled i restart │
├──────────────────────────┼────────────────────────────────────────────┼───────────────────────────────────────────────┤
│ Po przekroczeniu CPU     │ –                                          │ pod jest spowalniany, ale nie zabijany        │
└──────────────────────────┴────────────────────────────────────────────┴───────────────────────────────────────────────┘

Jednostki:
- 100m to 100 milicore'ów, czyli 0,1 rdzenia procesora; 1000m = 1 rdzeń.
- 256Mi to 256 mebibajtów, czyli w praktyce MB.

Krok 1: zmierz, ile pody zużywają naprawdę

W firmach najpierw się mierzy, a dopiero potem ustawia limity. Do pomiaru potrzebny jest dodatek metrics-server:
minikube addons enable metrics-server
Poczekaj około minuty, aż zbierze dane, i uruchom:
kubectl top pods -n portfolio
Zobaczysz np.:
NAME                                 CPU(cores)   MEMORY(bytes)
portfolio-backend-...                5m           280Mi
portfolio-db-0                       2m           40Mi
...
Wklej mi swój wynik, a dobierzemy wartości do Twoich liczb. Poniższe są typowe na start.

Krok 2: wartości w values.yaml

Dopisz resources do każdej sekcji:
frontend:
image: portfolio-frontend:latest
replicas: 1
resources:
requests: { cpu: 10m, memory: 32Mi }
limits: { memory: 64Mi }

backend:
image: portfolio-backend:latest
replicas: 1
resources:
requests: { cpu: 100m, memory: 384Mi }
limits: { memory: 768Mi }

postgres:
image: postgres:18-alpine
storage: 1Gi
resources:
requests: { cpu: 50m, memory: 128Mi }
limits: { memory: 256Mi }

mailpit:
enabled: true
resources:
requests: { cpu: 10m, memory: 32Mi }
limits: { memory: 64Mi }
{ cpu: 10m, memory: 32Mi } to ten sam słownik, który można rozpisać na dwie linie, tylko krócej.

Dlaczego nie ma limitu CPU? To częsta praktyka. Limit pamięci chroni przed wyciekiem. Limit CPU głównie spowalnia, zwłaszcza Javę, która przy starcie potrzebuje dużo procesora. Z limitem CPU Spring startowałby kilka razy dłużej. requests.cpu wystarczy, żeby każdy pod dostał swoją część procesora.

Krok 3: użyj tych wartości w szablonach

W każdym kontenerze, czyli w backend.yaml, frontend.yaml, postgres.yaml i mailpit.yaml, dodaj resources na tym samym poziomie co image:. Przykład dla backendu:
containers:
- name: backend
image: {{ .Values.backend.image }}
imagePullPolicy: IfNotPresent
resources:
{{- toYaml .Values.backend.resources | nindent 12 }}
ports:
- containerPort: 8080
W pozostałych plikach zamień .Values.backend na .Values.frontend, .Values.postgres albo .Values.mailpit.

Co tu jest nowego:

┌────────────┬───────────────────────────────────────────────────────────────────────────────────────┐
│  Element   │                                       Znaczenie                                       │
├────────────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ toYaml     │ zamienia fragment values.yaml z powrotem na tekst YAML, w całości z requests i limits │
├────────────┼───────────────────────────────────────────────────────────────────────────────────────┤
│ nindent 12 │ resources: ma 10 spacji wcięcia, więc zawartość dostaje 12                            │
└────────────┴───────────────────────────────────────────────────────────────────────────────────────┘

Dzięki toYaml w szablonie nie trzeba wypisywać każdego pola osobno. Wszystko, co wpiszesz w values.yaml, trafi do Kubernetesa.

Krok 4: sprawdź i wdróż

helm lint .\helm\portfolio\ -f .\helm\portfolio\values-local.yaml
helm template portfolio .\helm\portfolio\ -f .\helm\portfolio\values-local.yaml --show-only templates/backend.yaml
.\deploy.ps1
kubectl describe pod -n portfolio -l app.kubernetes.io/component=backend
W wyniku describe znajdź sekcję:
Limits:
memory:  768Mi
Requests:
cpu:     100m
memory:  384Mi

Tym razem zrestartuje się także baza, bo zmienia się opis jej poda. Dane zostaną na PVC.

--
check values:
helm template portfolio .\helm\portfolio\ -f .\helm\portfolio\values-prod.yaml --set secrets.dbPassword=ci-only --show-only templates/ingress.yaml
---

1. Klucz SSH

1. W menu po lewej wybierz Key Pairs, potem Create key pair.
2. Ustaw Name: portfolio-key, Type: ED25519, Format: .pem. Kliknij Create.
3. Przenieś pobrany plik do C:\Users\ewus9\.ssh\portfolio-key.pem.

2. Serwer

1. W menu wybierz Instances, potem Launch instances.
2. Ustaw:
    - Name: portfolio
    - AMI: Ubuntu Server 24.04 LTS, architektura 64-bit (x86)
    - Instance type: t3.small
    - Key pair: portfolio-key
    - Network settings: zaznacz Allow SSH traffic from → My IP, Allow HTTPS traffic from the internet i Allow HTTP traffic from the internet
    - Configure storage: 20 GiB gp3
3. Kliknij Launch instance.

3. Stały adres IP

1. W menu wybierz Elastic IPs, potem Allocate Elastic IP address, potem Allocate.
2. Zaznacz nowy adres i wybierz Actions → Associate Elastic IP address. Wybierz instancję portfolio i kliknij Associate.
3. Wpisz ten adres do values-prod.yaml, np. host: portfolio.13.60.1.2.nip.io, zacommituj i zrób push.

4. Test

Gdy przy instancji będzie Running i 2/2 checks passed, uruchom w PowerShellu:
ssh -i C:\Users\ewus9\.ssh\portfolio-key.pem ubuntu@ELASTIC-IP
Na pytanie o połączenie odpowiedz yes. Jeśli pojawi się UNPROTECTED PRIVATE KEY FILE, uruchom:
icacls C:\Users\ewus9\.ssh\portfolio-key.pem /inheritance:r /grant:r "$($env:USERNAME):R"
i spróbuj połączyć się jeszcze raz.

Napisz, gdy zobaczysz ubuntu@ip-...:~$. Wtedy zainstalujemy k3s i wdrożymy portfolio.

B2.3 Instalacja k3s

1. Aktualizacja systemu

sudo apt update && sudo apt upgrade -y
- sudo uruchamia polecenie z uprawnieniami administratora.
- apt to menedżer pakietów Ubuntu: update pobiera listę dostępnych aktualizacji, a upgrade -y je instaluje, bez pytania o potwierdzenie.

Jeśli pojawi się fioletowe okno z pytaniem o restart usług, naciśnij Enter.

2. Instalacja k3s

curl -sfL https://get.k3s.io | sh -
- curl ... https://get.k3s.io pobiera oficjalny skrypt instalacyjny k3s.
- | sh - od razu go uruchamia.

Skrypt instaluje k3s jako usługę systemową, która startuje sama po restarcie serwera. Razem z nią instaluje kubectl, Traefik (Ingress Controller) i local-path, czyli dyski dla PVC zapisywane na dysku serwera. Trwa to około minuty.

3. Dostęp do klastra dla Twojego użytkownika

k3s zapisuje dane dostępowe do klastra (kubeconfig) w pliku, który może czytać tylko root. Skopiuj je do siebie:
mkdir -p ~/.kube
sudo cp /etc/rancher/k3s/k3s.yaml ~/.kube/config
sudo chown ubuntu:ubuntu ~/.kube/config
chmod 600 ~/.kube/config
echo 'export KUBECONFIG=~/.kube/config' >> ~/.bashrc
source ~/.bashrc

┌───────────────────────┬──────────────────────────────────────────────────────────────────────────────────────┐
│       Polecenie       │                                      Znaczenie                                       │
├───────────────────────┼──────────────────────────────────────────────────────────────────────────────────────┤
│ mkdir -p ~/.kube      │ tworzy folder .kube w Twoim katalogu domowym (~ to /home/ubuntu)                     │
├───────────────────────┼──────────────────────────────────────────────────────────────────────────────────────┤
│ sudo cp ...           │ kopiuje plik dostępowy                                                               │
├───────────────────────┼──────────────────────────────────────────────────────────────────────────────────────┤
│ chown ubuntu:ubuntu   │ zmienia właściciela kopii na Ciebie                                                  │
├───────────────────────┼──────────────────────────────────────────────────────────────────────────────────────┤
│ chmod 600             │ tylko Ty możesz ją czytać i zmieniać; ten plik daje pełną kontrolę nad klastrem      │
├───────────────────────┼──────────────────────────────────────────────────────────────────────────────────────┤
│ echo ... >> ~/.bashrc │ przy każdym logowaniu ustawia zmienną KUBECONFIG, z której korzystają kubectl i helm │
├───────────────────────┼──────────────────────────────────────────────────────────────────────────────────────┤
│ source ~/.bashrc      │ wczytuje to ustawienie od razu, bez ponownego logowania                              │
└───────────────────────┴──────────────────────────────────────────────────────────────────────────────────────┘

4. Sprawdzenie

kubectl get nodes
kubectl get pods -A
Pierwsze polecenie powinno pokazać jeden węzeł ze statusem Ready. Drugie pokaże pody systemowe. Poczekaj, aż coredns, traefik, local-path-provisioner i metrics-server będą Running, a helm-install-traefik-... będzie Completed. Może to potrwać 1–2 minuty.

B2.4 Deploy portfolio

5. Helm

sudo snap install helm --classic
helm version
snap to drugi menedżer pakietów w Ubuntu. Instaluje aktualną wersję Helma.

6. Chart z GitHuba

git clone https://github.com/Szewczus/portfolio-deploy.git
cd portfolio-deploy
grep host helm/portfolio/values-prod.yaml
Ostatnie polecenie powinno pokazać host: portfolio.16.192.226.30.nip.io. Jeśli widzisz tam jeszcze ADRES-IP, zrób u siebie commit i push, a potem na serwerze git pull.

7. Hasło do bazy, tylko na serwerze

cat > ~/portfolio-secrets.yaml <<EOF
secrets:
dbPassword: "$(openssl rand -hex 24)"
EOF
chmod 600 ~/portfolio-secrets.yaml
- openssl rand -hex 24 losuje bezpieczne hasło (48 znaków 0-9a-f). Same litery i cyfry nie sprawiają problemów w YAML-u.
- cat > plik <<EOF ... EOF zapisuje tekst między EOF do pliku, z już wstawionym hasłem.
- chmod 600: tylko Ty możesz czytać ten plik.

Plik leży w katalogu domowym, poza repo, więc nigdy nie trafi do Gita. Hasło nie opuszcza serwera i nikt go nie widział, także w tej rozmowie.

8. Deploy

helm upgrade --install portfolio helm/portfolio \
-n portfolio --create-namespace \
-f helm/portfolio/values-prod.yaml \
-f ~/portfolio-secrets.yaml \
--wait --timeout 10m
To samo polecenie co w deploy.ps1, tylko:
- zamiast values-local.yaml są dwa pliki: values-prod.yaml z Gita i portfolio-secrets.yaml z hasłem,
- nie ma --set image=..., bo obrazy z GHCR są wpisane w values-prod.yaml,
- \ na końcu linii w Linuxie znaczy to samo, co ` w PowerShellu, czyli że polecenie ciągnie się dalej.

Pierwszy deploy potrwa kilka minut, bo serwer pobiera obrazy z GHCR i Docker Huba, a Spring Boot startuje. Po zakończeniu zobaczysz swoją instrukcję z NOTES.txt.

9. Test

kubectl get pods -n portfolio
Wszystkie cztery pody powinny być 1/1 Running. Potem w przeglądarce, także na telefonie, otwórz:
http://portfolio.16.192.226.30.nip.io
http://portfolio.16.192.226.30.nip.io/api/health

Jeśli któryś pod nie będzie Running, wklej mi wynik:
kubectl get pods -n portfolio
kubectl describe pod -n portfolio NAZWA-PODA | tail -20

---
Całość dla .dump

U Ciebie (PS C:\...>):
scp -i C:\Users\ewus9\.ssh\portfolio-key.pem C:\ścieżka\do\NAZWA.dump ubuntu@16.192.226.30:~/

Na serwerze:
# 1. kopia obecnej bazy, na wszelki wypadek
kubectl exec -n portfolio portfolio-db-0 -- pg_dump -U postgres -d portfolio -Fc > ~/backup-before-restore.dump

# 2. zatrzymaj backend
kubectl scale deployment portfolio-backend -n portfolio --replicas=0

# 3. wyczyść bazę
kubectl exec -n portfolio portfolio-db-0 -- psql -U postgres -d postgres \
-c "DROP DATABASE portfolio;" -c "CREATE DATABASE portfolio;"

# 4. wgraj dump
kubectl exec -i -n portfolio portfolio-db-0 -- pg_restore -U postgres -d portfolio --no-owner --no-privileges < ~/NAZWA.dump

# 5. uruchom backend
kubectl scale deployment portfolio-backend -n portfolio --replicas=1
kubectl get pods -n portfolio -w

┌─────────────────┬───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│      Opcja      │                                                                   Znaczenie                                                                   │
├─────────────────┼───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ -Fc (w kroku 1) │ kopia też w formacie custom, żeby w razie potrzeby przywrócić ją tym samym pg_restore                                                         │
├─────────────────┼───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ --no-owner      │ nie ustawiaj właścicieli tabel z dumpa; tabele należą do użytkownika, który wgrywa, czyli postgres                                            │
├─────────────────┼───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ --no-privileges │ pomiń uprawnienia (GRANT) z dumpa; jeśli dump powstał na innej bazie z innymi użytkownikami, nie będzie błędów typu role "..." does not exist │
└─────────────────┴───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┘

Ostrzeżenia w kroku 4: pg_restore może wypisać kilka linii WARNING albo errors ignored on restore. Zwykle chodzi o rzeczy, które już istnieją, np. schemat public. Wklej mi wynik, a ocenię, czy to coś ważnego.

Sprawdzenie, czy dane są:
kubectl exec -n portfolio portfolio-db-0 -- psql -U postgres -d portfolio -c "\dt"
kubectl exec -n portfolio portfolio-db-0 -- psql -U postgres -d portfolio -c "SELECT count(*) FROM contact;"
Potem otwórz stronę i zobacz, czy treść wygląda jak u Ciebie lokalnie.

-----
DEPLOY ARGOCD on local minikube
Krok 1.1: namespace i instalacja

W PowerShellu, w dowolnym folderze:

kubectl create namespace argocd
kubectl apply -n argocd --server-side --force-conflicts -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

- create namespace argocd: ArgoCD dostaje osobną „szufladę”, oddzieloną od portfolio i od Twoich innych aplikacji w default.
- apply -f https://...install.yaml: oficjalny plik instalacyjny ArgoCD w najnowszej stabilnej wersji. Zawiera Deploymenty, Serwisy, uprawnienia (RBAC) i CRD, czyli nowe typy zasobów Kubernetesa, m.in. Application. Dzięki nim w kolejnym kroku opiszesz aplikację w YAML-u tak jak Deployment.
- --server-side --force-conflicts: CRD ArgoCD są za duże dla zwykłego kubectl apply, które zapisuje kopię całego zasobu w adnotacji. Tryb server-side omija ten limit. Tak zaleca dokumentacja ArgoCD.

Krok 1.2: czekamy, aż pody wstaną

kubectl get pods -n argocd -w

-w (watch) odświeża listę na bieżąco. Gdy wszystkie mają Running i 1/1, wyjdź przez Ctrl+C. Pobieranie obrazów zajmie 1–3 minuty.

Co to za pody:

┌──────────────────────────────────┬────────────────────────────────────────────────────────────────────┐
│               Pod                │                                Rola                                │
├──────────────────────────────────┼────────────────────────────────────────────────────────────────────┤
│ argocd-server                    │ interfejs WWW i API, tu się logujesz                               │
├──────────────────────────────────┼────────────────────────────────────────────────────────────────────┤
│ argocd-repo-server               │ klonuje repo z GitHuba i renderuje chart, czyli robi helm template │
├──────────────────────────────────┼────────────────────────────────────────────────────────────────────┤
│ argocd-application-controller    │ porównuje wynik z klastrem i wdraża różnice; to serce ArgoCD       │
├──────────────────────────────────┼────────────────────────────────────────────────────────────────────┤
│ argocd-redis                     │ pamięć podręczna                                                   │
├──────────────────────────────────┼────────────────────────────────────────────────────────────────────┤
│ argocd-dex-server                │ logowanie przez SSO (GitHub, Google), teraz nieużywane             │
├──────────────────────────────────┼────────────────────────────────────────────────────────────────────┤
│ argocd-applicationset-controller │ tworzy wiele aplikacji z jednego wzoru, np. dev i prod             │
├──────────────────────────────────┼────────────────────────────────────────────────────────────────────┤
│ argocd-notifications-controller  │ powiadomienia, np. na Slacka                                       │
└──────────────────────────────────┴────────────────────────────────────────────────────────────────────┘

Krok 1.3: hasło admina

ArgoCD przy instalacji generuje losowe hasło i zapisuje je w Secrecie. Sekrety są zakodowane w base64, więc trzeba je odkodować:

$p = kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath="{.data.password}"
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p))

- Pierwsza linia pobiera samo pole password z Secretu.
- Druga dekoduje je z base64 do zwykłego tekstu.

Nie wklejaj mi tego hasła. Zapisz je u siebie.

Krok 1.4: wejście do interfejsu

W osobnym oknie PowerShella, bo to polecenie działa, dopóki go nie przerwiesz:

kubectl port-forward svc/argocd-server -n argocd 8443:443

Otwórz https://localhost:8443:
- Przeglądarka ostrzeże o certyfikacie, bo ArgoCD ma certyfikat self-signed. Na localhoście to normalne: Zaawansowane → Przejdź do localhost.
- Login: admin, hasło z kroku 1.3.
- ----

Krok 2.3: namespace i Secret dla dev

kubectl create namespace portfolio-dev
$b = New-Object byte[] 24; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
$pw = ($b | ForEach-Object { $_.ToString('x2') }) -join ''
kubectl create secret generic portfolio-secrets -n portfolio-dev --from-literal=DB_PASSWORD=$pw
- Druga i trzecia linia generują losowe hasło (48 znaków hex), tak jak openssl rand -hex 24 na serwerze.
- create secret generic tworzy Secret z kluczem DB_PASSWORD bezpośrednio w klastrze, z pominięciem Gita.
- Hasła nie musisz znać. Postgres i backend biorą je z Secretu.

Krok 2.4: definicja aplikacji ArgoCD

Nowy plik w repo: portfolio_deploy/argocd/portfolio-dev.yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
name: portfolio-dev
namespace: argocd
spec:
project: default
source:
repoURL: https://github.com/Szewczus/portfolio-deploy.git
targetRevision: main
path: helm/portfolio
helm:
releaseName: portfolio
valueFiles:
- values-dev.yaml
destination:
server: https://kubernetes.default.svc
namespace: portfolio-dev

┌────────────────────────────────────────┬─────────────────────────────────────────────────────────────────────────────┐
│                  Pole                  │                                  Znaczenie                                  │
├────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────┤
│ kind: Application                      │ nowy typ zasobu dodany przez ArgoCD (CRD z kroku 1.1)                       │
├────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────┤
│ repoURL, targetRevision, path          │ skąd brać chart: repo, gałąź main, folder                                   │
├────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────┤
│ valueFiles                             │ jak -f values-dev.yaml w helmie                                             │
├────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────┤
│ releaseName: portfolio                 │ zasoby będą się nazywać portfolio-backend itd.                              │
├────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────┤
│ server: https://kubernetes.default.svc │ „ten sam klaster, w którym działa ArgoCD”                                   │
├────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────┤
│ brak syncPolicy                        │ Manual sync: ArgoCD pokaże różnice, ale nic nie zrobi, dopóki nie klikniesz │
└────────────────────────────────────────┴─────────────────────────────────────────────────────────────────────────────┘

Repo jest publiczne, więc ArgoCD nie potrzebuje do niego hasła.

kubectl apply -f .\argocd\portfolio-dev.yaml
git add argocd; git commit -m "6 - ArgoCD application portfolio-dev"; git push

Krok 2.5: pierwszy Sync w interfejsie

1. Odśwież https://localhost:8443. Pojawi się kafelek portfolio-dev ze statusem OutOfSync (żółty), bo w Gicie są zasoby, których nie ma w klastrze.
2. Kliknij kafelek. Zobaczysz drzewko: Deploymenty, StatefulSet, Serwisy, Ingress, ConfigMap.
3. Kliknij SYNC → SYNCHRONIZE.
4. Obserwuj, jak zasoby robią się zielone. Status ma przejść na Synced i Healthy