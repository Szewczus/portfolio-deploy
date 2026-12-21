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