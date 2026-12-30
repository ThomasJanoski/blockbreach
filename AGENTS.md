# Projeto: BlockBreach — Tactical Voxel Heist FPS (Roblox)

## Resumo do Projeto
FPS híbrido tático de roubo/infiltração (stealth primeiro, combate como consequência do alarme).
Estética Voxel/Cubo com iluminação Future. Foco inicial (MVP): 1 mapa altamente rejogável, IA de Guardas (FSM), Tablet de energia/hacking e fuga com física de peso do loot.

## Estrutura e Fluxo de Trabalho (Rojo)
- `src/`: Todos os scripts `.luau` do jogo, sincronizados com o Roblox Studio via **Rojo** (`default.project.json`).
- `assets_blockbench/`: Modelos `.bbmodel` e exportações `.glb`.
- **SEMPRE** respeite `default.project.json` ao criar novos arquivos em `src/`.
- Nunca use APIs antigas do Roblox (proibido `wait()`, `spawn()`, `delay()`, `BodyVelocity`, `BodyGyro`). Use `task.wait`, `task.spawn`, `LinearVelocity`, `AlignOrientation`, `Workspace:Raycast` e `RunService`.
- Segurança máxima: NUNCA confie em dados enviados por `RemoteEvent` do cliente sem validação rigorosa no servidor.
- Avatar e NPCs padrão: **R15** (usar `UpperTorso`/`HumanoidRootPart`/`Head`; Viewmodel FPS usa braços dedicados presos à câmera para animação procedural limpa).

## Regra de Ouro das Skills
Antes de executar tarefas no Studio, modelagem 3D, UI ou sistemas em Luau, carregue a `skill` correspondente em `.opencode/skills/`.

- Escala 3D validada: manter padrão de 16 unidades no Blockbench (≈ 1 a 1.2 Studs no R6) e importar .glb na escala padrão do 3D Importer.

## Padrão de Nomenclatura (Obrigatório)
- **Idioma:** Todo o código, comentários técnicos, nomes de arquivos, pastas, instâncias no Studio, tags do CollectionService, Attributes, RemoteEvents e peças no Blockbench devem ser escritos em **Inglês**.
- **Formato:**
  - Use **`PascalCase`** para: arquivos/ModuleScripts (`SecurityCamera.luau`), pastas (`Server`, `Shared`), Models/MeshParts/Parts (`CameraBase`, `CameraHead`, `StatusLed`, `PowerBreaker`), Tags (`SecurityCamera`, `PowerBreaker`), Attributes (`BreakerId`, `SweepAngle`) e RemoteEvents (`SuspicionUpdated`).
  - Use **`camelCase`** para variáveis locais, parâmetros e propriedades internas de tabelas (`suspicionLevel`, `currentTarget`).
  - Use **`SCREAMING_SNAKE_CASE`** apenas para constantes (`MAX_DETECTION_RANGE`).