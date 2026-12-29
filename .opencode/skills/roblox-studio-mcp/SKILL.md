---
name: roblox-studio-mcp
description: Use sempre que precisar inspecionar o DataModel do Roblox Studio, criar instâncias no Workspace/Lighting, rodar playtests ou ler erros do Output via MCP.
---

# Guia de Operação do Roblox Studio MCP + Rojo

## Regra Crítica (Rojo vs Studio MCP)
1. **Todo código-fonte (Scripts, LocalScripts, ModuleScripts)** vive em `src/` e é sincronizado pelo **Rojo** (`default.project.json`).
2. **NUNCA** crie ou sobrescreva scripts sincronizados pelo Rojo usando as ferramentas de edição de script do MCP do Studio — edite os arquivos `.luau` diretamente em `src/` no disco.
3. **Use o MCP do Studio para:**
   - Explorar a árvore atual do jogo (`Workspace`, `ReplicatedStorage`, `StarterGui`, `Lighting`).
   - Criar/posicionar peças de cenário (`Part`, `Folder`, `Light`, `SurfaceAppearance`), configurar `Lighting` e instâncias não gerenciadas pelo Rojo.
   - Rodar `playtest` (ou código de diagnóstico no Edit Mode) e ler o `Output` para capturar erros em tempo real.

## Padrão de Verificação (Obrigatório)
Depois de criar ou alterar qualquer sistema em `src/`:
1. Verifique se os nomes e caminhos batem com `default.project.json`.
2. Rode um `playtest` curto via MCP do Studio (com o Rojo conectado).
3. Leia o `Output` do Studio para garantir zero erros vermelhos e zero warnings de `Infinite yield possible`.