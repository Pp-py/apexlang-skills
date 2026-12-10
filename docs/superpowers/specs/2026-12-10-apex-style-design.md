# Diseño (aprobado 10/12/2026): skill `apex-style` — guía UX/UI por app para agentes

## Contexto
En el bench v3 (10/12/2026) las dos apps pasaron todas las pruebas, pero la presentación varió entre corridas:
- B v2 tenía filas grises intercaladas y mensajes de éxito en español; B v3 los perdió.
- A puso breadcrumbs y el botón "Nuevo" en el lugar estándar; B no.

Nada le pedía esas convenciones al agente, así que salen o no por azar. `apex-ux` audita accesibilidad después de construir y, por contrato, no diseña. Falta una pieza que **oriente antes y durante la construcción** con las preferencias de cada app, como hacía antes un CSS de la casa, pero escrita para agentes.

## Qué quiere el usuario (decidido en la conversación)
- **Guía rápida para agentes, corta.** Por defecto rigen los patrones de Oracle; la guía solo anota lo que la app define distinto o en detalle. Nada de un catálogo enorme.
- **App nueva:** wireframe tomado del boceto del usuario si lo trae. Si no, el agente propone uno y el usuario lo aprueba antes de construir.
- **App existente:** al instalar la skill, un escaneo de los `.apx` reconoce los patrones presentes (ventanas, botones, validaciones, mensajes, navegación) y propone entradas para la guía.
- **Cambios a la guía:** el escaneo o el agente proponen, con lo encontrado (por ejemplo "3 de 5 reportes usan filas grises"). **Nada entra sin OK del usuario.**
- **Orquestador = despachador liviano:** antes de construir o cambiar una página, toma de la guía solo las líneas que aplican a ese tipo de página y se las pasa a la construcción (skills de Oracle). Un solo agente, sin subagentes.
- **Después de construir: evaluador-optimizador.** Compara la página con la guía, corrige lo evidente e informa los desvíos pronunciados. **Nunca bloquea** la entrega.
- **Forma:** skill nueva y liviana. `apex-ux` sigue como control de accesibilidad.

## Objetivos, no-objetivos, anti-objetivos
- **Objetivo:** que dos corridas sobre la misma app produzcan la misma presentación en lo que la guía fija.
- **No-objetivos:**
  - No es un gate.
  - No entra al manifiesto de entrega ni al estado de `delivery.py`.
  - No reemplaza los criterios de `apex-ux` ni las skills de Oracle.
  - No genera CSS propio.
- **Anti-objetivos (fracaso aunque funcione):**
  - Una guía que crece hasta sobrecargar al agente.
  - Correcciones en loop.
  - El agente agrega estilos a la guía sin OK del usuario.
  - Una regla de la guía contradice a Oracle o a un criterio FAIL de `apex-ux`. En ese caso gana `apex-ux` / Oracle, y el agente lo avisa.

## Enfoques considerados
| Enfoque | Resultado |
|---|---|
| **A. Ampliar `apex-ux`** | Descartado: mezcla un auditor que bloquea con una guía que nunca bloquea, y hace crecer la skill. |
| **B. Skill nueva liviana** | **Elegido por el usuario:** una responsabilidad, con su propio ciclo de vida (nace, se escanea, se aprueba, evoluciona). |
| **C. Dentro de `apexlang-delivery`** | Descartado: la creación y el escaneo al instalar no encajan ahí, y delivery crecería para todos los tipos de cambio. |

## Diseño

### 1. La guía de cada app
- **Ubicación** (decisión mía): `apex-style/<alias>.md` en el repo de la app, versionada con git. Los wireframes van en `apex-style/<alias>/wireframes/p<NNN>-<nombre>.md`.
- **Tope** (decisión mía): ~60 líneas sin contar los wireframes. Si una propuesta lo excede, el agente propone qué consolidar o retirar.
- **Encabezado:** `base: Oracle Universal Theme <versión>`. Lo que no figura sigue a Oracle.
- **Secciones fijas** (alineadas con los arquetipos de `apex-ux/criteria/`):
  - Global (idioma, mensajes, navegación)
  - Reportes
  - Formularios
  - Diálogos
  - Gráficos
  - Calendario
  - Validaciones
- **Líneas:** una regla por línea, en lenguaje llano. Si el escaneo puede leerla en el `.apx`, lleva una marca `[chk: <clave>]`, por ejemplo `- Filas intercaladas en reportes [chk: report.altRows]`. Sin marca, la juzga el agente.
- **Plantilla:** `skills/apex-style/template.md`, con el encabezado y las secciones vacías.

### 2. Wireframes
- Están en texto: un boceto ASCII más la lista de regiones, ítems y botones con su posición. Usan nombres de Universal Theme (región, slot, plantilla).
- Un boceto o captura del usuario se transcribe a ese formato.
- Sin boceto, el agente propone uno a partir del pedido y de los patrones de Oracle.
- El usuario lo aprueba antes de construir.
- Solo se exigen para **páginas nuevas**. Un cambio sobre una página existente usa la página misma.

### 3. Script `skills/apex-style/scripts/style-scan.py`
Reusa `framework/lib/apx.py` (`parse`, `walk`, `prop`, `collect`, `is_destructive`), igual que `ux-scan.py`. Tiene dos modos:
- **`propose [--app X] <dir>`:** cuenta los patrones presentes y lista propuestas con su frecuencia ("report.altRows: 3/5 reportes"). Señala las mezclas como "decidir". No escribe la guía.
- **`check [--app X] --guide <guía> <archivos .apx>`:** para cada línea con `[chk:]`, lista los desvíos con archivo y línea. Sale con 0 siempre que pudo leer, porque informa y nunca bloquea. Sale con 2 si falta la guía o algo no se pudo leer.

Claves iniciales, en un conjunto chico (decisión mía; más claves solo con un caso real):

| Clave | Qué lee en el `.apx` |
|---|---|
| `report.altRows` | template option de filas intercaladas en reportes clásicos/interactivos |
| `button.create.slot` | slot del botón de alta (por ejemplo `create`) |
| `nav.breadcrumb` | región breadcrumb en las páginas que no son de inicio |
| `msg.success.custom` | procesos DML con mensaje de éxito propio |
| `app.language` | `primaryLanguage` de la app |
| `delete.confirm` | botón destructivo con confirmación |
| `chart.valueLabels` | etiquetas de valor visibles en gráficos |

La salida es JSON simple en stdout, sin esquema nuevo ni evidencia de gate.

### 4. Despachador (en `SKILL.md`, sin código)
- **Antes de construir o cambiar una página:** leer el encabezado y la sección Global, más las secciones del tipo de página tocado, más el wireframe si la página es nueva. Pasar esas líneas como requisitos de construcción.
- **Si la app no tiene guía:** proponer crearla (escaneo en una app existente, plantilla y wireframe en una nueva) y seguir con Oracle por defecto mientras tanto. No frena.

### 5. Evaluador-optimizador (en `SKILL.md`)
Después de construir y antes de validar/importar:
1. Correr `style-scan.py check` sobre los `.apx` tocados.
2. Revisar a mano las líneas de la guía sin marca, solo las de las secciones despachadas.
3. **Corregir lo evidente en una sola vuelta:**
   - Un desvío `[chk:]` es evidente.
   - Uno sin marca lo es si contradice una línea literal de la guía.
4. Volver a correr `check` una vez. Lo que siga desviado se informa; no hay segunda vuelta.
5. Al final de la tarea, informar en el reporte y en las notas de la tarea:
   - los desvíos pronunciados (los que no se corrigieron, o los que se apartan del wireframe);
   - las propuestas de cambio a la guía, con su razón, para el OK del usuario.

### 6. Integración
- **`apexlang-delivery`:** en las rutas `ui`, `rule` y `full`, un paso "guía de estilo" antes de construir (despachar) y otro después de construir (evaluar/corregir). No suma gates, no cambia `route.SEQUENCE` y no toca el manifiesto. Las rutas `docs` y `access` no lo usan.
  - Archivos: `skills/apexlang-delivery/SKILL.md` y `routes/{ui,rule,full}.md`, con una línea cada uno.
- **`AGENTS.md`:** pasa a siete skills; se agrega la entrada de `apex-style` y su lugar en el ciclo: arquitectura → **guía** → construir → **evaluar estilo** → validar → …
- **`skills/apex-style/SKILL.md`:** objetivo, menos de 6 KB. Cubre:
  - contrato (hace, no decide, nunca bloquea);
  - crear la guía (nueva o existente);
  - despachar;
  - evaluar/corregir;
  - proponer cambios;
  - límites con `apex-ux` y Oracle;
  - red flags (agregar a la guía sin OK, segunda vuelta de corrección, guía por encima de un criterio FAIL de `apex-ux`).
- **Instalación:** la sección "Instalar en una app existente" de la SKILL indica correr `style-scan.py propose`. Sin hook nuevo.

### Archivos
- **Nuevos:**
  - `skills/apex-style/SKILL.md`
  - `skills/apex-style/template.md`
  - `skills/apex-style/scripts/style-scan.py`
  - `tests/integration/style-scan.sh` y sus fixtures en `tests/fixtures/style/`
- **Modificados:**
  - `AGENTS.md`
  - `skills/apexlang-delivery/SKILL.md` y `skills/apexlang-delivery/routes/{ui,rule,full}.md`
  - `tests/contract/surface.py`, si enumera las skills
  - `.github/workflows/ci.yml` (un paso para `style-scan.sh`)
  - README/índice de skills, si existe

## Lo que queda al constructor
- La forma exacta de leer cada clave en el `.apx`. Se mide sobre `FinOff/bench-v2`: `runs/b-v2-a9b0093/work-b.tgz` tiene filas grises y mensajes propios; `work-a` tiene breadcrumbs y `slot: create`. Son fixtures reales para los dos lados.
- Los textos de la SKILL, aplicando `mattpocock-skills:writing-for-agents`.

## Verificación
- **`tests/integration/style-scan.sh`:**
  - `propose` sobre fixtures con mezcla, que da frecuencias y marca "decidir";
  - `check` con la guía cumplida (sin desvíos) y con desvíos (archivo y línea);
  - guía faltante, que sale con 2;
  - `.apx` ilegible, que se informa.
- **Contra apps reales:**
  - `propose` sobre las copias de B v2, B v3 y A: debe reconocer filas grises y mensajes propios en B v2, `slot: create` y breadcrumbs en A.
  - `check` de B v3 contra una guía hecha con esas preferencias: debe listar los desvíos que el usuario vio en las capturas.
- **Pruebas existentes:** shellcheck, `tests/contract/run.sh`, `tests/integration/*.sh`.
- **Opcional, a confirmar antes de correr (costo):** una corrida de B en el bench (~35 min, ~USD 5) con una guía cargada, para ver si la presentación se mantiene. No se lanza sin OK del usuario.
- **Entrega:** PR con CI verde. No se mergea sin OK.

## Versión
Sale como **0.9.1**, sobre la 0.9.0 (PR #48): es una skill nueva y no toca la interfaz congelada.
