---
name: blockbench_voxel
description: Use sempre que for criar ou editar a geometria 3D voxel/cubo (armas, tablet, câmeras, disjuntores, cofres, móveis) no Blockbench MCP.
---

# Modelagem Voxel Profissional — Blockbench MCP (BlockBreach)

## 1. Inicialização Obrigatória
- Se tiver dúvida sobre os parâmetros exatos da versão carregada, chame `get_capabilities` com `include_tools=true`.
- Crie sempre projetos novos com `create_project` usando **`format: "free"`** (Generic Model). NUNCA use `java_block`, `bedrock` ou `bedrock_block`.
- Mantenha o editor no modo `edit`. NUNCA entre no modo `display`.

## 2. Planejamento Espacial ANTES de Criar Cubos (Regra Anti-Sobreposição)
Antes de chamar `place_cube`, escreva um pequeno orçamento de peças listando para cada cubo:
- Nome do cubo, grupo pai e intervalos `[from]` -> `[to]` nos eixos `X` (largura), `Y` (altura) e `Z` (profundidade, `-Z` = frente).
- **Regra da Junta Limpa:** Uma peça conectada deve **começar na face onde a anterior termina** (ou encaixar com recuo visível), NUNCA nascer enterrada dentro de outro cubo maior.
- **Evite Z-Fighting:** Duas faces nunca podem ocupar exatamente a mesma coordenada plana; dê pelo menos `0.1` a `0.5` de diferença quando um detalhe (lente, botão, LED, visor) ficar sobre outra superfície.

## 3. Hierarquia, UUIDs e Pivôs (Para Animação Procedural no Roblox)
- O alvo literal `"root"` é reservado para a raiz do Outliner. Se precisar de um osso/grupo mestre, nomeie como `rig_root`.
- Guarde e use os **UUIDs** retornados ao criar grupos/elementos e passe sempre `group` ao chamar `place_cube` para nenhum cubo nascer solto na raiz.
- **Regra Crítica do Pivô:** A `origin` de um grupo define **apenas o eixo de rotação**, e NÃO soma deslocamento às coordenadas dos cubos. Coloque os `from`/`to` de todos os cubos no espaço global de repouso do modelo e posicione a `origin` do grupo exatamente na junta onde aquela peça vai girar no Roblox (ex: dobradiça da porta, junta da cabeça da câmera, eixo do gatilho).
- Toda parte que se move ou acende via código no Roblox deve usar **Inglês em `PascalCase`** (ex: `RigRoot`, `CameraBase`, `CameraHead`, `StatusLed`, `Slide`, `Magazine`, `Trigger`, `VaultDoor`, `BreakerLever`) e ficar em um **grupo separado** com a `origin` na junta real.
- Salve sempre os arquivos em `PascalCase` (ex: `assets_blockbench/SecurityCamera.bbmodel` e `SecurityCamera.glb`).

## 4. Fluxo em Duas Etapas (Blockout Primeiro, Pintura Depois)
1. **ETAPA A — Blockout SEM TEXTURA:** Crie primeiro toda a silhueta usando `place_cube` sem textura (`untextured blockout`), com dimensões proporcionais (6 a 32 unidades no Generic Model; referência: 16 unidades = 1 bloco padrão).
2. **Inspeção Visual Obrigatória:** Rode `list_outline` para provar que nenhum cubo ficou na raiz e capture **2 screenshots** em ângulos diferentes (ex: 3/4 frontal e lateral) para inspecionar visualmente se há cubos flutuando, enterrados ou desproporcionais. Se houver erro visual, corrija as coordenadas antes de prosseguir.
3. **ETAPA B — Pintura e Salvamento:** Só depois da silhueta aprovada, carregue a skill `blockbench_textura` (se o usuário pedir cor/textura/exportação) e salve o `.bbmodel` dentro de `assets_blockbench/`.