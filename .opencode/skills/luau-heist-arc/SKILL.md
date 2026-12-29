---
name: luau-heist-arc
description: Use ao escrever ou refatorar qualquer código Luau do jogo (armas, IA de guardas FSM, hacking/energia, geração procedural, inventário/loot, animação procedural ou networking).
---

# Arquitetura Luau Moderna & Padrões do BlockBreach

## Regras Estritas de Luau
- Use `--!strict` no topo de todo novo ModuleScript e Script sempre que possível, com tipagem explícita em funções públicas e tabelas de estado.
- **Networking:**
  - `RemoteEvent` e `RemoteFunction` devem ser centralizados e tipados em um módulo compartilhado (ex: `ReplicatedStorage/Shared/Remotes`).
  - O Cliente apenas envia *intenções* (ex: "quero cortar este disjuntor", "disparei na direção X"). O Servidor valida distância, linha de visão (`Workspace:Raycast`), cooldown, estado do jogador e inventário antes de aplicar dano, loot ou hack.
- **Proibido APIs Legadas:**
  - Use `task.wait()`, `task.spawn()`, `task.delay()`.
  - Use `CollectionService` (Tags) para identificar guardas, câmeras, disjuntores, lasers e pontos de loot em vez de depender de nomes soltos na hierarquia.
  - Gerencie conexões e instâncias temporárias com um padrão explícito de `Cleanup`/`Destroy` (tabela de conexões ou Trove/Janitor) para evitar *memory leaks* entre partidas.

## Padrões dos Sistemas do Jogo
- **IA de Guardas (FSM):** Separe estados em módulos puros (`Patrol`, `Suspicious`, `Alerted`, `Combat`). Detecção usa dois cones de visão (curto alcance rápido / longo alcance progressivo) + checagem de ruído por raio + Raycast de oclusão.
- **Animação Procedural FPS:** Viewmodels e recuo usam módulos de `Spring` + `CFrame` conectados ao `RunService.RenderStepped` (nunca loops `while true do`).
- **Peso do Loot:** O peso carregado altera a velocidade do `Humanoid` no servidor e injeta parâmetros no `CFrame`/sway do viewmodel no cliente.