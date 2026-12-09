# FanCurve

Curva de ventiladores más agresiva para MacBook con Apple Silicon (probada en **MacBook Pro M5 Max, Mac17,6, macOS 27.2**). Hace que los ventiladores empiecen a girar antes y suban más rápido, para mantener la laptop más fría.

## Cómo funciona

| Pieza | Qué hace | Dónde se instala |
|---|---|---|
| `fancurved` | Servicio root: cada 2 s lee la temperatura y fija los RPM según la curva | `/Library/PrivilegedHelperTools/` + LaunchDaemon `local.fancurve.daemon` |
| `FanCurve.app` | Solo vive en la barra de menú (sin Dock): temperatura, RPM, on/off y nivel | `/Applications/` + LaunchAgent `local.fancurve.menubar` |
| `smcprobe` | Diagnóstico de solo lectura: lista claves de ventilador y sensores | se ejecuta desde `.build/` |

**Temperatura de control:** el mayor entre el promedio de los sensores de núcleos de CPU (`Tp*`) y el de GPU (`Tg*`), suavizado (sube rápido y baja lento) para que los ventiladores no oscilen.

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

## Instalar / desinstalar

```bash
./scripts/install.sh     # compila, pide Touch ID (o tu contraseña si no hay huella) e instala todo
./scripts/uninstall.sh   # quita todo y devuelve los ventiladores a macOS
```

Otros comandos:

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
- El objetivo es `F0Tg` (float) y el valor real es `F0Ac`.
- Configuración compartida: `/Library/Application Support/FanCurve/config.json` (root:admin, 0664). El servicio la valida y limita los valores.
