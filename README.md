# Biblia para KOReader

Lee sin internet los 66 libros en cinco ediciones en español (RV1909, ONBV, VBL, PDDPT y BES), compara versículos, subraya, vuelve a tu lectura y **busca pasajes por significado, tema o situación emocional 100% offline**.

## Instalar

1. Con [KOReader](https://koreader.rocks/) instalado, descarga [`Biblia-para-KOReader.zip`](https://github.com/Superpapotas/kindle-biblia/releases/latest/download/Biblia-para-KOReader.zip).
2. Cierra KOReader y extrae `biblia.koplugin` dentro de `koreader/plugins/`.
3. Abre KOReader y elige **Herramientas → Biblia**, o mantén pulsada la esquina superior derecha.

## Controles

- **Buscar (lupa):** escribe un tema, una frase recordada o cómo te sientes (ej. *"tengo miedo al futuro y no puedo dormir"*, *"el profeta que hizo flotar un hacha"*, *"no puedo perdonar"*). Funciona sin internet.
- **Comparar:** toca el número de un versículo.
- **Marcar / subrayar:** mantén pulsado el número de un versículo.
- **Navegar:** desliza o toca a la izquierda para retroceder y a la derecha para avanzar; pulsa **Salir** para volver a KOReader.

## Búsqueda semántica sin internet (`Brújula P1-v8 Soberano`)

El plugin incluye un motor de búsqueda semántica híbrida escrito en **LuaJIT puro** (`biblia_search.lua`, sin binarios externos ni Transformer en el lector), diseñado para correr en lectores e-ink con 512 MB de RAM:

- **Modelo `P1-v8 Soberano` (`18.3 MB`, formato `BIBP1V04`):** espacio de hash particionado sin colisiones (léxico/negaciones vs. n-gramas de caracteres), pooling Hopfield balanceado, proyección residual SwiGLU, gate adaptativo de 4 canales sin sesgo (que atenúa BM25 en consultas emocionales y lo activa en nombres propios), prototipos *Aspect-Split* podados y reranking `α-QE`.
- **Señales híbridas locales:** índice BM25 sin stopwords sobre BES + RV1909 (`lexico.bin`, `2.3 MB`) y grafo de referencias cruzadas OpenBible.info TSK (`grafo.bin`, `137 KB`).
- **Resultados en 515 consultas independientes (0% fuga):**
  - `GOLD-250` (5 categorías graduadas `0–3`): **59.6% R@1**, **80.8% R@5**, **88.4% R@10**, **69.1% MRR@10**, **51.3 nDCG@10**
  - Situaciones emocionales (`situacion_emocional`): **48.0% R@1**
  - Pares mínimos contrafactuales (`CF-59`): **64.4% Strict Both**, **54.2% R@5**
  - Velocidad medida en LuaJIT 2.1: **~10 ms/consulta** (x86)
- **Demo web en vivo (navegador, WASM):** [`https://bible-brujula.vercel.app`](https://bible-brujula.vercel.app)
- **Modelos abiertos, metodología y dataset de entrenamiento (Hugging Face):**
  - Modelos, motor LuaJIT, ablaciones y script de entrenamiento: [`Superpapotas1/brujula-biblia-es`](https://huggingface.co/Superpapotas1/brujula-biblia-es)
  - Corpus limpio (BES + RV1909 Dominio Público), consultas y benchmarks (`515` consultas): [`Superpapotas1/brujula-biblia-es-dataset`](https://huggingface.co/datasets/Superpapotas1/brujula-biblia-es-dataset)

Probado con KOReader 2026.07.1. [Créditos y licencias](biblia.koplugin/LICENCIAS.txt).
