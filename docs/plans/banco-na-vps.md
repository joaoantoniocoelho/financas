# Finanças: banco de dados no servidor

- **Slug:** banco-na-vps
- **Origem:** pedido ad hoc (plano do Pedro de 2026-12-10, revisado a pedido do João)
- **Status:** em execução — o João pediu revisão e implementação na mesma mensagem

> O repo é público. Este documento não cita o endereço do servidor, chaves nem valores reais.

## Contexto

Hoje cada aparelho guarda o próprio SQLite e os dados só passam de um para outro por
backup manual. A meta é ter um banco só, em um servidor, que o iPhone, o Mac e um agente
enxergam: o agente anota um gasto e ele aparece no iPhone.

O plano original foi conferido contra o código. O desenho geral está certo (um dono do
banco, regras em um lugar só, leitura por cópia, sem lançar offline). O que mudou está
em "O que a revisão corrigiu".

## O que a revisão corrigiu

Erros que quebrariam na prática:

1. **O teste `verify` não fecharia a `main`.** A proteção exige um check chamado
   exatamente `verify`. Um job em matriz gera `verify (macos)` e `verify (linux)`, e o
   check exigido ficaria pendente para sempre. Os jobs têm outros nomes e um job final
   chamado `verify` junta os resultados.
2. **Parte das regras não está em `Database.swift`.** "Criar o próximo mês" e "salvar
   recorrência já lançando no mês atual" estavam no `AppStore`, que depende de tela.
   Foram para o módulo de regras; sem isso o servidor não teria como executá-las.
3. **Editar algo que outro cliente já apagou corrompia o saldo.** O `UPDATE` não achava
   a linha, mas o ajuste de saldo era aplicado mesmo assim. Com um aparelho só isso não
   acontecia; com três clientes acontece. Agora a edição falha com "não encontrado".
4. **A data de "hoje" era fixada quando o banco abria.** Em um servidor que fica semanas
   no ar, o adiantamento de fatura sairia com data velha. Agora é lida a cada uso.
5. **Gravações não eram atômicas.** Salvar uma despesa são três comandos SQL sem
   transação; uma queda no meio deixava saldo e lançamento em desacordo. Todo comando
   agora roda dentro de uma transação, junto com o rastro e o número de versão.
6. **A cópia baixada seria alterada pelo app.** Abrir o banco roda migrações e cria os
   fundos padrão se não houver nenhum. O app mostraria fundos que não existem no
   servidor. A cópia abre em modo somente leitura, sem migração nem dados padrão.
7. **Ativar o servidor apagaria os dados locais.** A cópia do servidor fica em outro
   arquivo; o banco local continua intacto e volta ao desligar o modo servidor.
8. **Copiar o arquivo do banco em uso pode gerar cópia corrompida.** Cópia para download
   e backup usam `VACUUM INTO`, que o SQLite garante consistente.

9. **Importar backup falhava em Linux e podia zerar o banco.** A troca do arquivo usava
   uma função que só funciona direito no Mac; em Linux ela falhava e o tratamento do
   erro reabria um banco vazio. Só apareceu ao rodar os testes em contêiner. Agora a
   troca é um `rename`, atômico em qualquer sistema.

Melhorias:

- **Uma lista de comandos, definida uma vez** no módulo de regras (`Command`), usada pelo
  app local, pelo servidor e pelo app em modo servidor. Um único endpoint de gravação.
  Não há como o servidor e o app divergirem na lista.
- **Repetição segura.** O cliente manda um `Idempotency-Key`; se a rede cair e ele
  repetir, o servidor devolve a resposta anterior em vez de lançar o gasto duas vezes.
  Sem isso, um agente com rede ruim duplica despesas.
- **Dois papéis.** `admin` (iPhone, Mac) faz tudo; `writer` (agente) lança e consulta,
  mas não apaga mês, não importa backup e não lê o rastro. Limita o estrago de um agente.
- **Chaves guardadas como hash.** O `.env` de produção tem só o SHA-256 de cada chave.
  Se o `.env` vazar, as chaves não vazam.
- **Datas trafegam como dia de calendário** (`2026-12-09`), nunca como instante. O fuso
  do servidor passa a importar só para "hoje"; ainda assim fica em horário de Brasília.
- **Leitura em JSON para o agente** (`/v1/summary`), com os mesmos totais da tela. O
  agente não precisa abrir SQLite. A conta dos totais saiu do `AppStore` para o módulo
  de regras, para ser a mesma nos dois lados.
- **O agente não precisa saber o id do mês.** Sem `monthID`, o lançamento vai para o mês
  da data informada, ou para o mais recente se esse mês não existir.
- **A resposta devolve o que foi gravado** (valor, data, categoria, status, mês), que é
  o que a regra "o agente repete o que registrou" precisa.
- **Backup diário feito pelo próprio servidor**, e um a cada início do processo (cobre
  "antes de cada atualização"). Não depende de cron na VPS.
- **Carga inicial pelo próprio app.** Um botão envia o banco local do aparelho para o
  servidor (que faz backup antes). Nenhum arquivo de backup passa por chat.
- **O servidor mora em um pacote separado** (`Server/`). As dependências dele não entram
  no build do app.

## Objetivo e critérios de aceite

- [x] As regras compilam e os testes passam no macOS e no Linux.
- [x] CI com um check chamado `verify`.
- [x] Servidor: lançar despesa pela API, baixar o banco e ver o saldo certo, em teste.
- [x] Servidor recusa quem não tem chave e limita o papel `writer`.
- [x] App: modo servidor nos Ajustes, gravação pela API, leitura pela cópia, aviso sem
      conexão, modo local preservado.
- [ ] Fases 3, 5 e 6 (VPS, Cloudflare, carga inicial, agente): fora deste repo/sessão.

## Abordagem

```mermaid
flowchart LR
    iPhone[App no iPhone] -->|HTTPS + chaves| CF[Cloudflare]
    Mac[App no Mac] -->|HTTPS + chaves| CF
    Agente[Agente] -->|HTTPS + chave própria| CF
    CF -->|túnel| Servidor[financas-server]
    Servidor --> Banco[(SQLite)]
    Servidor --> Backup[(Backup diário)]
```

- `Sources/FinancasCore`: modelos, `Database`, `Command`, totais, rastro. Sem tela.
  Compila em Linux.
- `Server/`: pacote Swift com Hummingbird. Um `actor` é o único dono do banco.
- App: `AppStore` aplica `Command` no banco local ou envia ao servidor. Em modo
  servidor lê de uma cópia somente leitura, atualizada ao abrir, ao voltar para a
  frente, depois de cada gravação e ao puxar para atualizar.

| Tema | Decisão |
|---|---|
| Dono do banco | Só o servidor escreve |
| Gravar | `POST /v1/commands`, um comando por chamada, transação única |
| Ler (app) | `GET /v1/snapshot` com `ETag`; `304` quando nada mudou |
| Ler (agente) | `GET /v1/summary` em JSON |
| Versão | Contador em `app_metadata`, somado na mesma transação da gravação |
| Rastro | Tabela `server_audit` no mesmo banco, mesma transação |
| Sem internet | Consulta sim, lançamento não |
| Proteção | Chave de serviço da Cloudflare + chave por cliente (hash no servidor) |
| Backup | Ao iniciar e a cada 24 h, guarda os 30 mais recentes; e antes de importar |

API completa em [`docs/server.md`](../server.md).

## Fases

| Fase | O quê | Estado |
|---|---|---|
| 1 | Módulo de regras, comandos, CI `verify`, `.ipa` pelo GitHub | feito |
| 2 | Servidor, chaves, rastro, backup, testes, Docker | feito |
| 3 | Túnel, endereço e proteção na Cloudflare; subir na VPS | feito (2026-12-10) |
| 4 | Modo servidor no app | instalado no iPhone e no Mac; falta o teste de uso no iPhone |
| 5 | Carga inicial (botão no app) e conferência de saldos | pendente (João) |
| 6 | Ferramenta do agente | pendente (fora deste repo) |

Ordem segura para a troca: subir o servidor (3), conectar **um** aparelho e enviar os
dados dele (5), conferir os saldos, e só então conectar o segundo aparelho e o agente.

## Arquivos afetados

- `Package.swift` — alvo `FinancasCore`; alvos de tela só no macOS.
- `Sources/FinancasCore/*` — `Database`, `Models` (movidos), `Command`, `Summary`,
  `AuditLog`, `WireFormat`.
- `Sources/Financas/AppStore.swift` — comandos, modo servidor.
- `Sources/Financas/RemoteClient.swift`, `ServerSettings.swift` — cliente HTTP e Keychain.
- `Sources/Financas/SettingsView.swift`, `ContentView.swift` — cartão "servidor", aviso.
- `iOS/Financas.xcodeproj` — inclui a pasta `Sources/FinancasCore`.
- `Server/*` — pacote do servidor, testes, `Dockerfile`.
- `compose.prod.yaml`, `.env.example` — produção.
- `.github/workflows/*` — `verify` e `.ipa`.
- `Tests/*` — testes das regras separados dos testes de tela.

## Plano de testes

- Regras: os testes existentes, mais comandos, atomicidade, edição de item apagado,
  versão, cópia somente leitura, formato JSON.
- Servidor: autenticação, papéis, ciclo completo (lançar, baixar, conferir saldo),
  repetição com a mesma chave, `304`, importação, backup. Sempre em banco temporário.
- App: cliente HTTP com `URLProtocol` falso; `AppStore` em modo servidor.
- Linux: os testes das regras e do servidor rodam em contêiner.

## Riscos

- **Tela do modo servidor não foi testada em aparelho.** Compila para macOS e iOS; o
  comportamento real (Keychain, voltar do segundo plano) precisa de teste manual.
- **Conflito entre clientes:** vale a última gravação. Aceitável para um usuário só.
- **O rastro vai dentro da cópia baixada.** Cresce pouco, mas cresce.
- **Desfazer não é automático.** O rastro mostra quem fez o quê; a correção é apagar o
  lançamento pelo id ou restaurar um backup.
- **Backups ficam no mesmo disco da VPS.** Cada aparelho conectado guarda uma cópia
  completa, o que serve de cópia fora da VPS.
- **`.ipa` pelo GitHub:** fluxo escrito, não executado.
- **Valores reais já estão no repo público:** `Database.swift` cria dois fundos com nome
  e saldo de abertura. Já estava assim antes; tirar do histórico é decisão do João.

## Decisões que continuam com o João

1. Endereço do servidor.
2. Vai ter agente no Mac, ou você compila e instala?
3. Qual agente anota as compras.
4. Tirar os fundos reais do código (e do histórico do git)?

## Log de decisões

- 2026-12-09 — Hummingbird 2 + swift-crypto no pacote `Server/` — aprovado pelo João.
- 2026-12-09 — Sem lançar offline na primeira versão — mantido do plano original.
- 2026-12-09 — Um endpoint de comandos em vez de um por operação — a lista fica definida uma vez no módulo de regras.
- 2026-12-09 — Rastro e versão no mesmo SQLite — só assim ficam na mesma transação da gravação. Schema novo (`server_audit`) previsto pelo plano ("Rastro", "número de versão").
- 2026-12-09 — Alvos de tela condicionados a macOS no `Package.swift` — sem isso `swift test` no Linux tenta compilar SwiftUI.
- 2026-12-09 — Nada de branch/commit nesta sessão — regra global; o plano pede PR, que sai com `/ship`.
