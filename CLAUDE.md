# Denario — app de control de gastos (Android)

## Qué es
App personal (un solo usuario, solo Android) inspirada en **Cashew** (presupuestos, categorías, cuentas, gráficos simples).
Diferencial: **cargar gastos de Mercado Pago en ≤ 2 toques**, sin tipear nada.

## Regla de oro
Si una feature agrega pasos a la carga diaria de un gasto, está mal. La carga tiene que ser:
1. Pago en Mercado Pago → "Compartir comprobante" → elijo **Gastos** → la app abre con todo prellenado → **Guardar** (o se autoguarda con "Deshacer").
2. Mejor aún: la app lee la **notificación** de MP y deja el gasto en la bandeja "Por confirmar" sin que yo haga nada.

## Stack (decidido, no cambiar sin preguntar)
| Capa | Elección | Por qué |
|---|---|---|
| Framework | **Flutter** (Dart, última estable) | Cashew está hecho en Flutter: misma estética Material 3, buen soporte de plugins Android |
| Estado | **Riverpod** (con code-gen) | Simple, testeable |
| Base de datos | **Drift** (SQLite local) | Tipado, migraciones, queries reactivas. **Nada en la nube** |
| Navegación | **go_router** | Deep link desde el share intent |
| Recibir comprobantes | **share_handler** (o `receive_sharing_intent`) | Aparecer en el menú "Compartir" de Android para imágenes y PDF |
| OCR imágenes | **google_mlkit_text_recognition** | On-device, offline, gratis |
| Texto de PDF | **pdfrx** (extraer texto) → fallback: renderizar página a imagen + ML Kit | Los comprobantes de MP pueden venir en PDF o PNG |
| Notificaciones MP | **NotificationListenerService** (plugin `notification_listener_service` o canal nativo Kotlin propio) | Cero toques |
| Gráficos | **fl_chart** | Liviano |
| Backup | Export/import JSON + CSV a archivo local (SAF) | Sin servidor |
| Tests | `flutter_test`, tests unitarios del parser con fixtures | El parser es lo crítico |

Mail (Gmail) queda para **fase 2** (IMAP con contraseña de aplicación, o Gmail API en modo testing). No implementar en el MVP.

## Entorno
- Flutter SDK: `$env:USERPROFILE\Documents\FlutterSDK\flutter\bin` (3.47.8 / Dart 3.13.7). Si la sesión no lo tiene en el PATH: `$env:Path = "$env:USERPROFILE\Documents\FlutterSDK\flutter\bin;$env:Path"`.
- Android SDK: `%LOCALAPPDATA%\Android\Sdk`. JDK: el de Android Studio (`C:\Program Files\Android\Android Studio\jbr`).
- Codegen (Riverpod + Drift): `dart run build_runner build`. Los `*.g.dart` se commitean: después de tocar anotaciones, regenerar y commitearlos junto con el cambio.
- Drift guarda `DateTime` como texto ISO-8601 (`build.yaml`), con milisegundos y offset.
- Formato: `dart format lib test` antes de cada commit.
- Tipografía: Bricolage Grotesque (OFL, en `assets/fonts/`, empaquetada: la app no tiene internet) para montos y títulos (`kDisplayFont`, display/headline/title del tema); el cuerpo queda en la fuente del sistema. El gasto del mes (`BigAmount`) es el único elemento fuerte del Home: no sumarle tarjetas de color ni degradés al lado.
- Distribución: la app se llama **Denario** (`app.denario`) y se comparte como APK. Build: `flutter build apk --release --target-platform android-arm,android-arm64` (un solo APK para todos; versionCode = número de build). No mezclar con `--split-per-abi` (sube el versionCode a 2000+build y después el APK común no actualiza). Se firma con `denario-release.jks` (fuera del repo, `CN=Denario`); sin ese archivo no hay actualizaciones. La app vieja (Gastos, otro applicationId) usaba otro keystore.
- Ícono: se dibuja en `lib/core/branding/logo.dart` (`DenarioLogoPainter`, moneda tinta con borde de perlas y una D sobre amarillo, grilla de 108) y se regenera con `flutter test tool/generate_icons_test.dart`.
- Color: amarillo Denario (`kDenarioYellow` #FFD000, paleta por defecto). En modo claro `primary` es tinta (`kDenarioInk`) porque el amarillo no se lee sobre fondo claro; el amarillo va en tabs, FAB e indicadores (`primaryContainer`). En oscuro `primary` es el amarillo.
- Nada personal en la app: instalación nueva sin objetivos, prompts sin datos del dueño, tests con nombres ficticios.

## Privacidad
- Sin backup automático de Android (`allowBackup="false"` + `data_extraction_rules.xml`): nada se sube a Google Drive.
- Comprobantes reales sin anonimizar van solo en `test/parsers/fixtures/raw/` (ignorado por git). Se versionan únicamente los anonimizados.

## Hitos
- **Hito 0** — Esqueleto: proyecto, dependencias, estructura, tema M3, go_router, Riverpod, APK debug.
- **Hito 1** — Datos (tablas, DAOs, seed de categorías y cuentas) + carga manual + Home.
- **Hito 2** — Compartir comprobante → confirmación → Guardar (2 toques). Parser de comprobantes MP.
- ~~**Hito 3** — Notificaciones de MP~~: descartado por el usuario (oct 2026). La carga es por compartir comprobante.
- **Hito 4** — Presupuestos, estadísticas (torta + barras), backup JSON/CSV.

## Fase 2 (no implementar en el MVP)
- Lectura de mail: Gmail por IMAP con contraseña de aplicación.
- Otros bancos y billeteras.
- Widget de pantalla de inicio.
- Gastos recurrentes.
- Cuotas de tarjeta.

## Arquitectura
```
lib/
  core/          # theme, router, utils (formato de moneda ARS, fechas)
  data/          # Drift: tablas, DAOs, migraciones
  domain/        # modelos + lógica pura (categorizer, dedupe)
  ingest/        # TODO lo que convierte algo externo en un Gasto
    share/       # recibe archivo compartido
    ocr/         # imagen/PDF -> texto
    notifications/  # listener de notificaciones MP
    parsers/     # texto -> ParsedTransaction (mercado_pago_parser.dart, etc.)
  features/      # pantallas: home, add_edit, inbox, budgets, categories, stats, settings
test/
  parsers/fixtures/   # textos reales (anonimizados) de comprobantes y notificaciones
```

## Modelo de datos (mínimo)
- `accounts` = billeteras (id, nombre, tipo: mercado_pago / efectivo / banco / tarjeta / inversión, moneda ARS o USD, color, saldo inicial en centavos de su moneda). Saldo actual = saldo inicial + movimientos confirmados; "ajustar saldo" mueve el saldo inicial, nunca inventa un gasto.
- `categories` (id, nombre, ícono, color, tipo gasto/ingreso, parentId nullable)
- `transactions` (id, monto en **centavos int**, moneda, fecha, descripción, contraparte, categoryId, accountId, transferAccountId (destino si es transferencia), transferAmountCents (lo que entró en el destino si es de otra moneda; null = igual al monto), tipo: gasto/ingreso/transferencia, source: manual/share/notification/email, externalId (nº de operación MP) **UNIQUE**, status: confirmed/pending, createdAt)
- `merchant_rules` (patrón de contraparte → categoryId) — se aprende cuando corrijo una categoría
- `budgets` (categoryId nullable, monto, período)
- `app_settings` (clave/valor). `ownerNames`: los nombres con los que figuro en los comprobantes de MP; se aprenden al guardar una transferencia y deciden si fue enviada, recibida o entre cuentas propias.
- Las transferencias entre billeteras propias no cuentan como gasto ni ingreso del mes.
- Dólares: cada movimiento guarda la moneda de su billetera. Totales y resúmenes se muestran en pesos usando `app_settings.usdRate` (centavos de peso por US$ 1, se edita en Ajustes); sin cotización, los dólares no se suman.
- Billetera por defecto al cargar: Mercado Pago (`AccountsDao.defaultAccount`). El formulario muestra siempre "Sale de" / "Entra a" con una billetera elegida.
- `investment_valuations` (accountId, fecha, valor): "Actualizar valor" de una billetera de inversión. Ganancia = valor actual − (primer valor + transferencias netas posteriores); la lógica pura está en `lib/domain/investments.dart`. Categoría de ingreso "Rendimientos" para intereses/dividendos.
- IOL vía Claude (`lib/domain/iol_snapshot.dart`, `lib/features/accounts/iol_sync_sheet.dart`): la app **nunca habla con IOL** ni tiene permiso de internet. "Actualizar desde IOL" abre Claude (`claude.ai/new?q=`, con `url_launcher`) con un pedido; Claude usa su conector de IOL y responde un bloque `GASTOS_IOL_V1` + JSON que vuelve por el portapapeles. "Aplicar" registra la valuación y guarda la última foto de tenencias en `app_settings` (`iolSnapshot:<accountId>`). "Consultar a Claude" abre una charla de asesoramiento: las órdenes las confirma el usuario en el chat y después IOL las aprueba por mail.
- Objetivos (`lib/domain/goals.dart`, `lib/features/goals/`): `goals` (escalones en dólares de hoy; el mayor es el objetivo final) y `net_worth_snapshots` (foto mensual). Cuentan todas las billeteras; el aporte es ingresos menos gastos de los últimos 3 meses completos, sin "Rendimientos". Proyección mes a mes con rendimiento real, separando dólares y pesos; supuestos en `app_settings.goalAssumptions`.
- Reflexión de fin de mes (`lib/domain/reflection.dart`, `lib/features/reflection/`): `monthly_reflections`, una por mes y tipo. Las charlas de inversiones y de gastos nunca se mezclan: **el prompt de inversiones no recibe gastos**. Claude cierra con un bloque `GASTOS_REFLEXION_V1`. Los aprendizajes solo entran a los prompts si el usuario los tilda, y van como preferencias antes de las reglas de EJECUCIÓN, que no cambian.
- Revisar con MAGO (`lib/domain/mago.dart`, `lib/features/mago/`): para lo que no se compartió. La app copia un pedido para MAGO (el asistente de Mercado Pago) y abre MP; MAGO responde un bloque `GASTOS_MP_V1` + JSON (el lector también acepta tabla o líneas sueltas) que vuelve por el portapapeles (al volver se lee solo si trae el marcador; se pueden pegar varias partes). Se compara con los movimientos del mes de la billetera Mercado Pago: nº de operación → mismo monto y sentido ±2 días → misma contraparte ±1 día (= dato distinto). Muestra faltantes (con categoría sugerida; los que van a tu nombre se ofrecen como transferencia entre billeteras, destildados), distintos y "solo en la app". Nada se guarda hasta "Aplicar" (con Deshacer); los agregados van con `source: mago`. La app nunca habla con MP. Formato pedido: `SALDO | x`, `RESERVAS | y` y una línea por movimiento `DD/MM/AAAA | egreso/ingreso | monto | contraparte | tipo | nº op` (resiste OCR y el corte de línea del chat: una línea sin fecha continúa la anterior). La respuesta llega copiada o como **capturas** (file_picker + OCR on-device, se borran del cache). Con `SALDO`, una tarjeta compara el saldo de MP con el de la app (incluyendo los cambios tildados) y ofrece igualarlo moviendo el saldo inicial. Contrapartes que son bancos/brokers propios (`ownWalletFor`: Invertironline → billetera IOL) y tu propio nombre en cualquier orden (`sameOwnerName`, también en los comprobantes) se sugieren como transferencia entre billeteras.
- "Analizar con Claude" (`lib/data/export/claude_report.dart`): informe Markdown con prompt + resúmenes + CSV, que el usuario copia o guarda (SAF). La app nunca lo envía sola; por defecto oculta nombres de personas.

## Reglas de ingesta
- **Dedupe por número de operación de MP** (`externalId`). Si la notificación y el comprobante llegan los dos, queda uno solo.
- El archivo compartido se copia a cache, se procesa y **se borra** apenas termina (éxito o error). Nunca se guardan comprobantes.
- Si el parser no está seguro (falta monto o fecha), abrir el formulario prellenado con lo que haya; nunca perder el dato.
- Categoría automática: primero `merchant_rules`, después lo que indica el tipo de comprobante (transferencia a una persona → "Transferencias a personas"; recibida → "Transferencias recibidas"; si el CUIT del destino es de empresa, 30/33/34, no se sugiere), después heurísticas por palabras clave, si no "Sin categoría".
- Montos siempre en centavos (`int`). Formato argentino: `$ 12.345,67`.

## Convenciones
- Idioma de la UI: español rioplatense. Código e identificadores en inglés.
- Cada parser nuevo viene con fixtures + tests. `flutter test` tiene que pasar antes de dar algo por terminado.
- `flutter analyze` sin warnings.
- Commits chicos y descriptivos.
- Migraciones Drift (esquemas congelados en `drift_schemas/`, hoy v5): para subir de versión, bump de `schemaVersion` en `database.dart`, correr `dart run drift_dev make-migrations` (guarda el nuevo JSON y genera `test/drift/` + helpers `stepByStep`) y completar `onUpgrade` con `stepByStep(...)`.
  Después correr el test de migración generado (`flutter test test/drift`) y `dart run build_runner build`.
  No se llama `validateDatabaseSchema()` en `beforeOpen` porque `drift_dev` es dev_dependency y no puede importarse desde `lib/`; esa validación vive en el test de migración.

## Subagentes (en `.claude/agents/`)
- `parser-specialist` — parsers de comprobantes/notificaciones + tests con fixtures.
- `android-integration` — manifest, share intent, NotificationListener, permisos, código Kotlin nativo.
- `data-layer` — Drift: esquema, DAOs, migraciones, dedupe, backup.
- `ui-builder` — pantallas estilo Cashew, Material 3.
- `reviewer` — revisa diffs: bugs, regla de los 2 toques, privacidad, tests.

Delegá a ellos las tareas de su área; el agente principal coordina y mantiene este archivo actualizado.
Los subagentes **no pueden crear subagentes** ni commitear: solo el coordinador delega y commitea.
