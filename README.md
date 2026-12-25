# FanCurve

**Control de ventiladores para Mac con Apple Silicon (M1 a M5).** Hace que los ventiladores empiecen a girar antes y suban más rápido que con macOS, para mantener el Mac más fresco. Se maneja desde la barra de menú.

*Fan control for Apple Silicon Macs: a menu bar app and a background service that start the fans earlier than macOS does. The app and docs are in Spanish.*

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/menu-oscuro.png">
    <img src="docs/menu-claro.png" width="380" alt="Menú de FanCurve: interruptor, temperaturas, RPM y gráfico que compara la curva de FanCurve con la de macOS">
  </picture>
</p>

> [!WARNING]
> FanCurve controla los ventiladores con permisos de administrador y claves de hardware que Apple no documenta. Solo está probado en un MacBook Pro M5 Max; en los demás modelos es experimental. Úsalo bajo tu responsabilidad.

## Qué hace

- Adelanta la curva de los ventiladores entre 0 y 50 %, a tu elección.
- Muestra en vivo la temperatura de CPU y GPU y los RPM de cada ventilador.
- Compara en un gráfico tu curva con la de macOS.
- Se enciende y apaga con un interruptor.
- Devuelve el control a macOS al apagarlo, al dormir el Mac o si algo falla.

Más ventilador significa menos temperatura, pero también más ruido y algo más de consumo.

## Instalación

Necesitas un Mac con Apple Silicon y ventilador, macOS 14 o posterior y las herramientas de Xcode (`xcode-select --install`).

```bash
git clone https://github.com/SebastianEPH/FanCurve.git
cd FanCurve
./scripts/install.sh
```

El script compila el proyecto, pide Touch ID o tu contraseña y deja todo iniciado. FanCurve arranca solo con el Mac.

### Actualizar

En el menú, haz clic en **Buscar actualizaciones**. Si hay una versión nueva, aparece **Actualizar a la versión…**: la descarga, la verifica, pide tu contraseña y reinicia FanCurve. También busca sola cada 6 horas consultando GitHub, pero nunca instala nada sin que lo pidas.

Cada cambio de código se prueba y se publica automáticamente en [Releases](https://github.com/SebastianEPH/FanCurve/releases).

### Desinstalar

Para quitarlo por completo y devolver los ventiladores a macOS:

```bash
./scripts/uninstall.sh
```

## Cómo se usa

1. Haz clic en el ventilador de la barra de menú; al lado verás la temperatura actual.
2. Usa el **interruptor** para activar o desactivar FanCurve.
3. En **Adelanto de la curva**, elige cuánto antes deben arrancar los ventiladores. Más porcentaje: más fresco y más ruido.

### Cómo leer el menú

| Elemento | Qué significa |
|---|---|
| CPU / GPU | Temperatura promedio de cada una |
| Ventilador 1 / 2 | Velocidad real en este momento |
| Curva activa: 36 °C → 76 °C | Temperatura de arranque y de velocidad máxima |
| Línea azul | Tu curva de FanCurve |
| Línea naranja punteada | Curva de macOS (aproximada) |
| Punto | Temperatura y RPM actuales |

En la captura, con un adelanto del 40 %, los ventiladores arrancan a 36 °C en vez de 60 °C y llegan al máximo a 76 °C en vez de 100 °C.

## Macs compatibles

El chip, los ventiladores y los sensores se detectan al arrancar; no hay que configurar nada.

| Chip | Claves de modo | Sensores (CPU / GPU) | Estado |
|---|---|---|---|
| M5, M5 Pro, M5 Max | `F0md`, directo | `Tp*` / `Tg*` | Probado solo en M5 Max (Mac17,6) |
| M4 y variantes | `F0Md`, con desbloqueo `Ftst` | `Tp*` y `Te*` / `Tg*` | Sin probar en un equipo real |
| M3 y variantes | `F0Md`, con desbloqueo `Ftst` | `Tf*` y `Te*` / `Tf1*`, `Tf2*` | Sin probar en un equipo real |
| M1, M2 y variantes | `F0Md`, directo o con `Ftst` | `Tp*` / `Tg*` | Sin probar en un equipo real |

Con `Ftst`, macOS puede tardar unos segundos en ceder los ventiladores; mientras tanto el menú muestra "Tomando el control". Los MacBook Air no tienen ventilador, así que solo se ven las temperaturas. Los Mac con Intel no son compatibles.

La curva de macOS usada como referencia es una aproximación hecha en el M5 Max; en otros modelos puede variar.

## Si no funciona en tu Mac

Desactiva FanCurve en el menú (si está instalado) y ejecuta:

```bash
./scripts/diagnose.sh
```

Mueve los ventiladores unos segundos, los devuelve a macOS y guarda el resultado en `fancurve-diagnostico.txt`. Revísalo y adjúntalo en un [issue](https://github.com/SebastianEPH/FanCurve/issues).

## Cómo funciona

| Pieza | Qué hace | Dónde se instala |
|---|---|---|
| `fancurved` | Servicio root: cada 2 s lee la temperatura y fija los RPM según la curva | `/Library/PrivilegedHelperTools/` + LaunchDaemon `local.fancurve.daemon` |
| `FanCurve.app` | Solo vive en la barra de menú (sin Dock): temperatura, RPM, on/off y nivel | `/Applications/` + LaunchAgent `local.fancurve.menubar` |
| `smcprobe` | Diagnóstico de solo lectura: lista claves de ventilador y sensores | se ejecuta desde `.build/` |

**Temperatura de control:** el mayor entre los promedios de los sensores de CPU (por tipo de núcleo) y de GPU, suavizado (sube rápido y baja lento) para que los ventiladores no oscilen.

### La curva

La curva de serie (aproximación de macOS) arranca a 60 °C y llega al máximo a 100 °C. El **adelanto** mueve toda la curva hacia abajo un % de su temperatura de arranque y conserva su forma. Con el **30 %** (por defecto), 60 × 0,30 = 18 °C antes:

| Temperatura (de serie) | Con 30 % | Velocidad (entre mín. y máx.) |
|---|---|---|
| 60 °C | **42 °C** | mínima (1350 RPM) |
| 80 °C | 62 °C | 20 % |
| 90 °C | 72 °C | 50 % |
| 100 °C | 82 °C | 100 % (5349 / 5777 RPM) |

Por debajo de 42 °C (con 3 °C de histéresis) el control vuelve a macOS, que deja los ventiladores apagados o en silencio. El nivel se cambia desde la barra de menú (0–50 %).

### Activar / desactivar

Arriba del menú hay un interruptor: **verde** = FanCurve controla los ventiladores; **gris** = macOS los controla como de fábrica (el servicio sigue corriendo, pero no toca nada). Con la curva desactivada, la barra muestra `OFF` junto a la temperatura.

### Gráfico en el menú

El menú de la barra muestra las dos curvas del ventilador 1 en RPM: **azul continuo** = FanCurve (nivel actual) y **naranja punteado** = macOS (aproximada). Un punto marca la temperatura y los RPM reales de este momento, y se actualiza cada 2 s aunque el menú esté abierto. Al pasar el cursor por encima ves los RPM de ambas curvas a esa temperatura.

Para generar el gráfico como imagen (depuración): `/Applications/FanCurve.app/Contents/MacOS/FanCurve --render-chart grafico.png [dark]`.

## Seguridad

El control vuelve a macOS (`F0md = 0`) en todos estos casos:
- el servicio se detiene o se desinstala (SIGTERM, SIGINT o SIGHUP);
- el Mac se va a dormir (al despertar, la curva se retoma sola);
- no se pueden leer los sensores, o falla una escritura en el SMC (tras 3 fallos se pausa 60 s);
- la curva está desactivada en el menú.

Además, los cambios de RPM están limitados (+700 / −200 RPM por ciclo) y el objetivo siempre queda entre el mínimo y el máximo de cada ventilador. El macOS sigue protegiendo el chip con su propio throttling.

## Comandos útiles

```bash
swift test                                                # pruebas de la curva
swift run smcprobe                                        # ver sensores y claves (solo lectura)
tail -f /var/log/fancurved.log                            # registro del servicio
cat "/Library/Application Support/FanCurve/status.json"   # estado actual
sudo /Library/PrivilegedHelperTools/fancurved restore     # devolver los ventiladores a macOS ya
```

## Detalles del M5 Max

- 2 ventiladores: `F0*` (1350–5349 RPM) y `F1*` (1350–5777 RPM).
- El modo es `F0md` / `F1md` (en minúscula; en chips anteriores era `F0Md`). 0 = automático, 1 = manual. No existe `Ftst`: el modo manual se acepta directamente.
- Nombres de sensores de M1 a M4: proyecto [Stats](https://github.com/exelban/stats). Desbloqueo `Ftst`: [macos-smc-fan](https://github.com/agoodkind/macos-smc-fan).
- El objetivo es `F0Tg` (float) y el valor real es `F0Ac`.
- Configuración compartida: `/Library/Application Support/FanCurve/config.json` (root:admin, 0664). El servicio la valida y limita los valores.
