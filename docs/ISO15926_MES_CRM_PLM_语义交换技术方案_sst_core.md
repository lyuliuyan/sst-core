# 基于 SST Core 的 ISO 15926 MES / CRM / PLM 语义交换技术方案

| 项目 | 内容 |
|---|---|
| 文档编号 | SST-LCI-TECH-01 |
| 版本 | V1.0（初稿，待评审） |
| 编制日期 | 2026 年 11 月 19 日 |
| 上游依据 | 《SST-LCI 语义层术语与参考数据库（RDL）设计规范》SST-LCI-SPEC-TERM-01 V1.0 |
| 实现基线 | `github.com/semanticstep/sst-core`（Go 1.25，单 module 多包） |
| 适用读者 | 语义层建模人员、适配器/网关开发人员、平台运维与标准符合性评审人员 |

> [!NOTE]
> 本方案是术语与 RDL 分册的**实施分册**：分册规定"必须是什么"（术语、RDI 元数据、R-01～R-08 约束、校验分级、职责边界），本方案规定"用 sst-core 的哪个机制实现、缺口如何补齐、代码怎么写"。二者冲突时，以分册的术语定义为准。

---

## 1　范围与依据

### 1.1 建设目标

在不改造 CRM、MES、PLM 内部数据模型的前提下，以 sst-core 为语义中间层引擎，建成一条符合 ISO 15926 的语义交换链路，达成四项可度量的结果：

| 目标 | 度量口径 |
|---|---|
| 语义一致 | 接收方仅凭报文中的 RDI 标识即可解释数据含义，字段名映射表数量为零 |
| 变更可追溯 | 任一技术事实可回溯到"谁、何时、以哪条源系统标识、在哪个 commit"写入 |
| 基线可移交 | 任一交付批次可导出一份自描述报文（含 RDL 快照标识与模板版本号），离线可校验 |
| 参考数据唯一 | 全部受控术语集中在一处治理，业务报文中不出现术语定义正文 |

### 1.2 规范性引用文件

- SST-LCI-SPEC-TERM-01　《SST-LCI 语义层术语与参考数据库（RDL）设计规范》V1.0（本方案的约束来源，其表 6 的 R-01～R-08 为强制条款）
- ISO 15926-1 / -2　生命周期数据集成的概述与概念数据模型（元模型实体与谓词的规范来源）
- ISO/TS 15926-4 / -6　初始参考数据；参考数据的开发与验证方法（RDL 词条治理方法）
- ISO/TS 15926-7 / -8　模板方法；OWL 实现（模板与概念层的表达形式）
- ISO 80000 系列　量与单位（计量单位的取值来源）
- ISO 10303-21 / -242　STEP Part 21 物理文件与 AP242（几何与拓扑数据的通道，不进入语义层正文）
- W3C RDF 1.1 / OWL 2 / SKOS / SHACL　序列化、本体语言、概念组织与形状约束

### 1.3 对分册强制条款的符合性声明

| 条款 | 分册要求 | 本方案的机制落点 | 保证强度 |
|---|---|---|---|
| R-01 | 元模型实体只取 15926-2 定义 | `rdf:type` 宾语白名单校验 + `lci`/`pim` 词汇包编译期常量 | 机制强制 |
| R-02 | 商务实体不作顶层实体 | 客户/订单/工单只能落在 `pim:PartyRole`、`pim:Constraint` 节点上，网关拒绝其它 `rdf:type` | 机制强制 |
| R-03 | 实例必须分类 | 规则引擎逐节点检查 `pim:hasClassifiedReferenceData` ≥ 1 | 自研规则 |
| R-04 | RDI 不得用作 `rdf:type` | 规则引擎检查 `rdf:type` 宾语所属 NamedGraph 不在 RDL 命名空间 | 自研规则 |
| R-05 | 分类目标须匹配 | 读取 RDL 中 `pim:isClassifiedAs`，与实例 `rdf:type` 做子类闭包比较 | 自研规则 |
| R-06 | 报文不内嵌定义 | 语义包只含 RDI IRI；RDL 图不参与报文打包（打包器按命名空间过滤） | 流程约定 + 打包器 |
| R-07 | 标识与分类分离 | `pim:identifiedBy` 只接受字面值，`pim:hasClassifiedReferenceData` 只接受 IRI，类型即约束 | 机制强制 |
| R-08 | 状态与时间必填 | 实例层：业务状态谓词 `pim:hasBusinessState` 与记录时间 `pim:hasRecordedTime` 均必填；RDL 侧：`pim:hasReferenceDataStatus` 必填。两组都由规则引擎逐节点检查 | 自研规则 |

> [!WARNING]
> 表中"自研规则"是指 sst-core 现版本**不提供**、必须由本项目的校验服务实现的部分，详见 §2.2 与 §6.2。评审时应据此确认工作量分布，不得假定核心库已覆盖。

### 1.4 不在本方案范围

1. CRM 客户主数据、订单行项、金额与账期，MES 排产、班次、报工流水，PLM 工程计算与仿真原始数据的建模与存储；
2. 产品几何形状与拓扑的语义交换正文——按分册 §1.2 由 STEP（ISO 10303）通道承担，本方案只负责其**引用与基线关联**（§9）；
3. 业务审批流与营销类信息的跨系统流转。

---

## 2　sst-core 能力基线与缺口

### 2.1 可直接复用的能力（均已在代码中核实）

| 能力 | 代码位置 | 在语义交换中的角色 |
|---|---|---|
| RDF 图模型与三元组读写 | `sst.NamedGraph` / `sst.IBNode.AddStatement` / `AddStatementAlt` | 技术事实与引用的载体 |
| 早绑定词汇包（编译期类型检查） | `vocabularies/lci`（ISO/TS 15926-12，279 项）、`qau`（ISO 80000，830 项，含 `Month/Year/Day/Hour/Second`）、`sso`（AP242 领域模型，798 项）、`rep`（10303 表示模式）、`owl`/`rdfs`/`rdf`/`xsd`/`skos`/`sh`/`ssmeta` | 概念层与谓词常量，杜绝自由文本拼写 |
| 词汇包生成 | `tools/compiler`（读 `github.com/semanticstep/sst-ontologies` 的 Turtle，`LoadDictOntologies` 也接受 `os.DirFS`） | 把 `pim`/`tpl` 项目本体编译为 Go 包 |
| 只读字典 Stage | `sst.StaticDictionary()`、`Dictionary.Vocabulary()/Element()` | 内建本体的运行时访问 |
| 数据集与版本 | `Repository.OpenDataset`（`Dataset(ctx, iri)`）、`Dataset.Branches/SetBranchCommit/CheckoutBranch/CheckoutCommit/CheckoutRevision`、`CommitDetails` | RDI 冻结、基线比对、移交 |
| 提交与工作区 | `Repository.OpenStage`、`Stage.Commit(ctx, msg, branch)`、`Stage.MoveAndMerge`、`Stage.AlignHistory`、`NamedGraph.LinkToRepository` | 语义包入库事务 |
| 图级引用 | `NamedGraph.AddImport/RemoveImport/DirectImports`（须同一 Stage），`Stage.ReferencedGraphs` | 业务图引用 RDL 图的机制 |
| 仓库间增量同步 | `Repository.SyncFrom(ctx, from, sst.WithBranch(...), sst.WithDatasetIRIs(...))`，仅 `LocalFullRepository` 与 `RemoteRepository` 支持 | CRM→MES、PLM→MES 的定向分发 |
| 多仓库托管 | `sst.NewLocalSuperRepository` / `sst.NewSuperServer` / `OpenRemoteSuperRepository` / `SuperRepository.Get/Create/Delete/List` | 语义中间层的物理载体 |
| 序列化 | `RdfFormatTurtle`、`RdfFormatTriG`；`Stage.RdfWrite`（TriG 可写多图）、`sst.RdfRead(reader, format, sst.StrictHandler, mode)` | 语义包与基线移交文件 |
| 二进制交换文件 | `Stage.WriteSstFilesDirectory`、`Repository.ExtractSstFile`、`LocalFlatRepository`（目录即 `.sst`） | 离线移交与归档 |
| 全文检索 | `Repository.Bleve().SearchInContext(ctx, req)`；派生映射 `SSTDeriveInfo`（默认 `defaultderive.DeriveInfo()`，字段 `mainType/graphID/literal/label`） | 按序列号、分类、状态检索资产 |
| 原文档托管 | `Repository.DocumentSet/Document/Documents/DocumentDelete` | `hasLocation` 引用之外的原件留档 |
| 一致性校验 | `tools/validate.Validate(stage, kinds...)`、`ValidateAll(vStage, refStages...)`，`KindRdfType/KindDomainRange/KindFunctionalProperty`；`ValidateReport.FormatHumanReadable()` | 入库前第一道关口 |
| 认证与授权 | `sstauth.AccessMode_None/ReadOnly/ReadWrite/Admin`、`ContextWithAuthProvider`、`RepositoryServerConfig{RepoDir,Issuer,ClientID,ServerCert,Verbose,DeriveInfo,PerRepoAuth}`、`PerRepoClientID` | 每仓库独立受众与 RBAC |
| 审计日志 | `Repository.Log(ctx, start, end *int)`、`Repository.Info(ctx, branch)` | 变更与同步留痕 |
| STEP 通道 | `step/p21.Parse`、`step/ap242xmlimport`、`step/ap242xmlexport`、CLI `importp21`/`importap242xml`/`exportap242xml` | 几何数据的进出，不落入语义层正文 |
| 运维与 AI 接口 | `cli/`（交互式 `sst > ...`）、`mcp/`（26 个工具，含 `repository_sync_from`、`stage_trig`、`stage_validate`） | 值守、排障、AI 辅助比对 |

### 2.2 缺口与处置决策

| 编号 | 缺口（现状事实） | 对方案的影响 | 处置决策 |
|---|---|---|---|
| G-01 | 15926-2 的 `PartyRole`、`Constraint`、`IndirectProperty`、`ClassifiedReferenceData` 及谓词 `identifiedBy`、`hasClassifiedReferenceData`、`isClassifiedAs`、`hasRole`、`hasConstraint`、`affects`、`relatesTo`、`hasUnitOfMeasure` **未编译**进 `vocabularies/*` | 分册 §2.2、§2.3 的实体与谓词无法直接以 Go 常量书写 | 新增项目本体 `pim.ttl`（附录 B），用 `tools/compiler` 生成 `vocabularies/pim`；类优先复用 `lci.*`，仅补齐 15926-2 独有实体与谓词（§4.2） |
| G-02 | SHACL 侧仅有 `validate.ExtractShapes`（提取并打印 NodeShape/PropertyShape），`validate.ValidateStage` 生成的 `sh:ValidationReport` 恒为 `sh:Conforms=false` | 分册 §6.2 的形状不能作为可直接执行的门禁 | 双层策略：把形状的判定语义翻译为 Go 规则引擎（§6.4）实现强制；SHACL 文件与形状库仍作为交付物维护，供外部校验器与跨组织互认（§6.3） |
| G-03 | 公开序列化格式只有 Turtle 与 TriG；`Stage.RdfWrite` 在 Turtle 下只写第一个图 | 分册 §7.2 的"JSON-LD 推送 + RDF/XML 打包"不能由核心库直接产出 | 批量基线用 TriG（天然多图）；增量推送由 exchange-gateway 内置 `trig2jsonld` 转换器（TriG→内部三元组→JSON-LD），不改核心库；RDF/XML 仅在对外互认时经转换器导出（§5.6） |
| G-04 | 无 ISO/TS 15926-7 模板引擎（无 template 实例化执行器） | 模板无法以可执行工件下发 | 以"谓词结构约定 + 模板注册表 + 规则引擎模板一致性检查"等价实现；模板定义以 Turtle 存于 `sst-ref-onto` 仓库，版本号写入报文头（§4.6） |
| G-05 | 无 SPARQL 引擎；查询走 Bleve + 图遍历 API | 复杂多跳查询需在应用层组装 | 高频查询固化为 Go 遍历函数（`IBNode.ForAll/GetObjects`）+ Bleve 候选集缩小；对外查询 API 由网关封装（§5.4） |
| G-06 | RDI 的"状态、版本、责任方"等治理元数据无内建字段 | 分册 §3.3 的必备元数据需自定义 | 全部以 RDF 谓词落在 RDL 图内（§4.4），状态用三个受控 RDI 个体表达，版本以 commit hash + `pim:rdlSnapshot` 表达 |
| G-07 | `SyncFrom` 在 `LocalBasic/LocalFlat` 上返回 "not supported" | 边缘缓存节点不能直接拉取 | 边缘侧只读副本改用 TriG/`.sst` 文件分发（`WriteSstFilesDirectory` / `ExtractSstFile`），同步一律走 Full/Remote 仓库（§5.3） |
| G-08 | 属于 SuperRepository 成员的仓库调用 `RegisterIndexHandler` 返回 `ErrNotAvailable` | 无法逐仓库改索引映射 | 派生映射在服务级 `RepositoryServerConfig.DeriveInfo` 统一配置；若个别仓库需专属字段，用 `SSTDeriveInfo.DeriveDocuments` 内按 NamedGraph IRI 分支（§8.3） |
| G-09 | `IBNode.AddStatement` 在三元组已存在时 panic | 适配器重放/幂等写入有风险 | 适配器统一使用 `AddStatementAlt`（返回 error）并在写前做 `GetObjects` 去重；网关对导入报文按节点粒度 upsert（§5.2） |

---

## 3　总体架构

### 3.1 分层视图

```mermaid
graph TB
    subgraph SRC["① 源系统层（自治，不改内部模型）"]
        CRM["CRM<br/>客户/合同/交付物清单"]
        MES["MES<br/>工单/制造活动/实测值"]
        PLM["PLM<br/>产品定义/设计结构/变更"]
        OPS["运维系统<br/>维护活动/状态"]
    end

    subgraph ADP["② 适配层（Go 微服务）"]
        A1["crm-adapter<br/>DB→RDF 语义包"]
        A2["mes-adapter"]
        A3["plm-adapter"]
        A4["step-bridge<br/>AP242/P21 ↔ 引用"]
    end

    subgraph GW["③ 交换网关层 sst-exchange-gateway"]
        G1["报文受理<br/>TriG/JSON-LD 解析"]
        G2["规则引擎<br/>R-01~R-08 + 分级"]
        G3["打包器<br/>RDL 快照 + 模板版本"]
        G4["查询分发<br/>Bleve + 图遍历"]
    end

    subgraph CORE["④ 语义中间层（sst-core）"]
        S1["SuperRepository"]
        S2["sst-ref-rdl<br/>参考数据库"]
        S3["sst-ref-onto<br/>pim/tpl/shape"]
        S4["crm / mes / plm / ops<br/>业务技术事实"]
        S5["exchange<br/>报文归档"]
        S6["BBolt + Bleve + Vault"]
    end

    subgraph TRUST["⑤ 信任与运维"]
        T1["Keycloak OIDC + RBAC"]
        T2["审计 repo.Log"]
        T3["CLI / MCP"]
    end

    CRM --> A1 --> G1
    MES --> A2 --> G1
    PLM --> A3 --> G1
    PLM -.几何.-> A4 -.引用.-> G1
    OPS --> G1

    G1 --> G2 --> S1
    S1 --> S2 & S3 & S4 & S5
    S1 --> S6
    G3 --> S5
    G4 --> S6
    S1 <--> T1
    S1 --> T2
    T3 --> S1
    S4 -.SyncFrom 定向分发.-> S4
```

### 3.2 SST-LCI 概念与 sst-core 构件的对应

| 分册概念 | sst-core 构件 | 说明 |
|---|---|---|
| 语义中间层 | 一个 SuperRepository 实例（`sst.NewSuperServer` 暴露的 gRPC 服务） | 不执行业务计算，只做语义对齐、事实封装、基线管理、查询分发 |
| RDL | 仓库 `sst-ref-rdl` 中的一组 NamedGraph，每模块一图一图即一 Dataset | `http://reference.sst-lci.net/rdl/<module>#` |
| RDI 标识 | `NamedGraph.GetIRINodeByFragment("<Term>")` 得到的 IRI 节点 | 报文只传 IRI，符合 R-06 |
| 语义包 | 一个 Stage 的待提交变更集 + 一个 TriG 文件（含报文头图） | Stage 是事务边界，`Commit` 是提交点 |
| 基线 | `master` 分支的 commit hash；`baseline/<日期>-<序号>` 具名分支 | `Dataset.Branches` 可枚举，`CheckoutCommit` 可复现 |
| 模板 | `pim`/`tpl` 图中的谓词结构约定 + 模板注册表 RDI | G-04 的等价实现 |
| 一致性校验 | `tools/validate` + 网关规则引擎 | 错误级在 `Commit` 之前拦截 |
| 交换报文传输 | `Repository.SyncFrom`（系统间）/ TriG 文件（组织间） | 见 §5.3 |
| 文档原文引用 | `pim:hasLocation` 字面值 + `Repository.DocumentSet` 哈希 | 只存引用与必要留档 |

### 3.3 命名空间与 IRI 规范（固定，不得由实施方变通）

| 前缀 | 基 IRI | 用途 | 承载位置 |
|---|---|---|---|
| `lci` | `http://ontology.semanticstep.net/lci#` | ISO/TS 15926-12 概念层类与关系 | 内建 `vocabularies/lci` |
| `pim` | `http://reference.sst-lci.net/pim#` | 15926-2 补齐实体与谓词（G-01） | 仓库 `sst-ref-onto`，图 `pim` |
| `tpl` | `http://reference.sst-lci.net/tpl#` | 模板定义与模板版本注册 | 仓库 `sst-ref-onto`，图 `tpl` |
| `shape` | `http://reference.sst-lci.net/shape#` | SHACL 形状 | 仓库 `sst-ref-onto`，图 `shape` |
| `exch` | `http://reference.sst-lci.net/exchange#` | 报文头词汇 | 仓库 `exchange` |
| `sst-ref` | `http://reference.sst-lci.net/rdl/<module>#` | 私有 RDL 词条，模块 ∈ `role/equipment/activity/property/constraint/document/state/unit/dim` | 仓库 `sst-ref-rdl` |
| `sst-inst` | `http://data.<tenant>/<system>/<domain>#` | 业务技术事实实例 | 仓库 `crm`/`mes`/`plm`/`ops` |
| `qau` | `http://ontology.semanticstep.net/qau#` | ISO 80000 量与单位 | 内建 |
| `sh` | W3C SHACL | 形状词汇 | 内建 `vocabularies/sh` |

IRI 书写与解析的三条硬性约定：

1. **图 IRI 不带尾部 `#`，节点 IRI = 图 IRI + `"#"` + fragment**。这是 `NamedGraph.CreateIRINode(fragment)` 的展开规则（`sst/ibnode.go` 中 `ibNodeString.iri()` 直接拼接 `baseIRI + "#" + fragment`）：图 IRI 写成 `http://data.acme.net/mes/serial-batch`，则 `CreateIRINode("unit_0001")` 得到 `http://data.acme.net/mes/serial-batch#unit_0001`。因此 §3.3 表中基 IRI 列描述的是**展开后的节点 IRI 形态**，不是 `CreateNamedGraph` 的入参；而 RDI 同理：词条 `<…/rdl/equipment#ref_equipment_air_compressor>` 属于图 `<http://reference.sst-lci.net/rdl/equipment>`（注意图 IRI 无尾部 `#`）。
2. **fragment 即条目名，但 fragment 只在 owning 图内有效**：`GetIRINodeByFragment("Role_Customer")` 只能查到本图节点。跨图与跨仓库引用必须写**完整 IRI**（`sst.IRI("http://data.acme.net/crm/contract-constraint#ctr_ORD-20261012-003")`）作为三元组宾语；该宾语所属图进入 `Stage.ReferencedGraphs`，不复制正文（R-06）。`NamedGraph.AddImport` 只用于**同一 Stage 内**的图级依赖声明，不得用来"引用 RDL 仓库"。
3. **Dataset 标识稳定**：`WithDatasetIRIs` 内部按 `iriToUUID` 把图 IRI（去掉尾部 `#`）映射为 UUID（非 `urn:uuid:` 走 SHA-1 name-space-URL）。因此业务域图的 IRI **一经发布不得改名**，否则历史同步指令失效。

### 3.4 仓库拓扑与选型

| 仓库名 | 实现类型 | 图（=Dataset）划分 | 写权限 | 说明 |
|---|---|---|---|---|
| `sst-ref-onto` | LocalFull | `pim`、`tpl`、`shape` | 本体管理员（Admin） | 概念层与模板，变更须走评审分支 |
| `sst-ref-rdl` | LocalFull | `rdl/role`、`rdl/equipment`、`rdl/activity`、`rdl/property`、`rdl/constraint`、`rdl/document`、`rdl/state`、`rdl/unit`、`rdl/dim` | RDL 管理员（Admin） | 每个模块一图，Approved 只在 `master` |
| `crm` | LocalFull | `crm/customer-role`、`crm/contract-constraint`、`crm/deliverable` | crm-adapter（ReadWrite） | 只放"与资产绑定的技术履约信息" |
| `mes` | LocalFull | `mes/activity`、`mes/serial-batch`、`mes/test-result`、`mes/rework` | mes-adapter（ReadWrite） | 制造履历与实测值 |
| `plm` | LocalFull | `plm/product-definition`、`plm/structure`、`plm/change` | plm-adapter（ReadWrite） | 产品定义与变更，几何仅引用 |
| `ops` | LocalFull | `ops/maintenance-activity`、`ops/state-change` | ops-adapter（ReadWrite） | 运维侧活动与状态 |
| `exchange` | LocalFull | `exchange/payload-archive`、`exchange/validation-report` | gateway（ReadWrite） | 报文与校验报告留档，满足"事后争议"取证 |

> [!NOTE]
> 全部仓库由同一个 SuperRepository 托管，因此 OIDC 受众按 `sstauth.PerRepoClientID(superClientID, repoName)` 派生为 `<clientID>#<repoName>`（`NewSuperServer` 在配置了真实 Issuer 时自动开启 `PerRepoAuth`）。这把"谁能写哪个仓库"直接落到 Keycloak 客户端层面，是 R-02/R-06 的组织性保障。

---

## 4　语义层数据模型设计

### 4.1 三层概念结构

```mermaid
graph TD
    A["概念层<br/>lci（ISO/TS 15926-12）+ pim（补齐的 15926-2 实体/谓词）"] --> B["参考层 RDL<br/>sst-ref 命名空间下的受控词条（实例，非类）"]
    A --> C["实例层<br/>sst-inst 命名空间下的业务技术事实"]
    B -. "pim:isClassifiedAs 限定可挂载的概念类" .-> A
    C -. "pim:hasClassifiedReferenceData 指向 RDI" .-> B
    D["模板层 tpl<br/>谓词结构约定"] -. "约束 C 的形状" .-> C
    E["形状层 shape<br/>SHACL（对外互认）"] -. "等价翻译" .-> F["网关规则引擎"]
```

分工严格对应分册 §3.1：概念层只有骨架、不含业务词汇；设备类别、角色、约束类型、属性类型、单位、状态全部由 RDL 提供。建模时的判断顺序固定为**先能否用既有概念层实体承载 → 再是否新增 RDI → 最后才动模板结构**。

### 4.2 pim 扩展本体（处置 G-01）

sst-core 的 `lci` 包提供概念层的类骨架，但分册表 2、表 3 依赖的 15926-2 实体与谓词不在其中。新增 `pim.ttl`（完整源见附录 B），用本体编译器生成 Go 词汇包：

```powershell
# 1) 将 pim.ttl / tpl.ttl 放入 sst-ontologies 仓库（开发期可用本地目录）
# 2) 在 sst_core 模块根目录执行
go get github.com/semanticstep/sst-ontologies@latest
go mod tidy
go run ./tools/compiler        # 产出 vocabularies/pim、更新 vocabularies/dict
```

编译器为每个术语生成 `sst.Element` 常量与 `ElementInfo`（含 `ASubtypeOf`、`ADomain`、`ARange`、`AnObjectProperty` 等），并生成 `AsIs_*` / `AsKind_*` 标记方法，使 `IBNode.Is(pim.PartyRole)`、`IsKind(lci.PhysicalObject)` 成为编译期可检查的用法。

**pim 新增元素清单（固定）**

| 元素 | 类别 | 定义要点 | 挂载/校验约束 |
|---|---|---|---|
| `pim:PartyRole` | owl:Class，`rdfs:subClassOf lci:ArrangedIndividual` | 参与方在特定关系中的角色 | 必须恰有一条 `pim:hasClassifiedReferenceData`，宾语属 `rdl/role` |
| `pim:Constraint` | owl:Class，`subClassOf lci:Individual` | 对对象/属性/活动的限定条件 | 分类宾语属 `rdl/constraint` |
| `pim:IndirectProperty` | owl:Class | 需经关系指向对象的属性（带单位与限值） | 必须有 `pim:relatesTo`、`pim:hasValue`、`pim:hasUnitOfMeasure` |
| `pim:ClassifiedReferenceData` | owl:Class | RDI 的类型（分册：RDI 是实例不是类） | 只出现在 RDL 图内 |
| `pim:ReferenceDataState` | owl:Class | 词条状态类型 | 三个个体：`Draft`/`Approved`/`Deprecated` |
| `pim:ClassificationDimension` | owl:Class | 分类维度，用于互斥判定 | 每条可作分类的 RDI 必须声明维度 |
| `pim:hasClassifiedReferenceData` | ObjectProperty，域＝任一实例，值域＝`pim:ClassifiedReferenceData` | 语义消歧的唯一依据 | R-03/R-04/R-05 |
| `pim:isClassifiedAs` | ObjectProperty，域＝RDI，值域＝概念层类 | RDL 治理侧入口约束 | 规则 R-05 的比较基准 |
| `pim:identifiedBy` | DatatypeProperty（`xsd:string`） | 外部系统标识 | R-07：只接受字面值 |
| `pim:hasRole` / `pim:hasConstraint` | ObjectProperty | 角色与约束挂载 | 域统一为 `lci:Individual`（实物、活动、约束均可挂载），避免 domain 过窄阻断合法建模 |
| `pim:affects` | ObjectProperty，域 `lci:Activity`，值域 `lci:PhysicalObject` | 制造履历与资产实例的连接 | Activity 必填 |
| `pim:relatesTo` | ObjectProperty，域 `pim:IndirectProperty` | 间接属性所指对象 | 必填 |
| `pim:hasValue` / `pim:hasUnitOfMeasure` | Datatype / Object（值域＝`rdl/unit` ∪ `qau:*`） | 数值与计量单位 | 单位禁止自由文本 |
| `pim:hasStartDate` / `pim:hasEndDate` | DatatypeProperty（`xsd:dateTime`） | 活动起止 | Activity 必填 |
| `pim:hasRecordedTime` | DatatypeProperty（`xsd:dateTime`） | 记录生成时间 | R-08 必填 |
| `pim:hasBusinessState` | ObjectProperty，值域＝`rdl/state` | 生命周期状态 | R-08 必填 |
| `pim:hasDocument` / `pim:hasLocation` / `pim:hasDescription` | Object / Datatype | 原文引用与说明 | 只存地址，不内嵌正文 |
| `pim:hasReferenceDataStatus` / `pim:replaces` | ObjectProperty | 词条状态与替代链 | 治理侧使用 |
| `pim:hasClassificationDimension` | ObjectProperty | 分类↔维度 | 互斥校验使用 |

**与 lci 既有元素的取舍**

| 语义 | lci 中相近元素 | 决策 | 理由 |
|---|---|---|---|
| 外部标识 | `lci:IdentificationByLiteral` | 采用 `pim:identifiedBy` | 分册表 3 与 SHACL 示例均以 `identifiedBy` 为准，保持与规范一致；lci 元素保留给概念层内部推理 |
| 物理对象/活动/事件/文档 | `lci:PhysicalObject`、`lci:Activity`、`lci:Event`、`lci:DocumentType`、`lci:InformationObject` | 直接复用，不新增 | R-01 要求顶层类只取标准定义 |
| 参与方（人/组织） | `lci:Person`、`lci:Organization` | 复用，身份用 `pim:PartyRole` 表达 | 满足 R-02"客户不作一级实体" |
| 量与单位 | `qau:Month`、`qau:Second` 等 830 项 | 单位 RDI 优先指向 `qau:*` | 避免重复维护 ISO 80000 |
| 结构组成 | `lci:HasPart`/`lci:PartOf`、`lci:HasParticipant` | 复用 | 装配结构与技术履历 |

### 4.3 RDL 建模：必备元数据的落地

分册表 4 的八项元数据全部以三元组落在 RDL 图内，一条都不允许只在 Excel 里存在：

| 分册字段 | RDL 中的表达 | 取值约束 |
|---|---|---|
| 标识（IRI） | 节点自身 IRI | 发布后不改写；改名即新条目 |
| 中文标签 | `rdfs:label "空压机"@zh` | 与项目术语表一致 |
| 英文标签 | `rdfs:label "air compressor"@en` | 标准英文术语 |
| 定义说明 | `skos:definition "…指…，不含…"@zh` | 一句话＋排除项 |
| `isClassifiedAs` | `pim:isClassifiedAs lci:PhysicalObject` | 值域限于概念层类 |
| 版本 | 条目所在 RDL 图的 commit hash ＋ 报文头 `exch:rdlSnapshot` | 单调、发布即冻结 |
| 状态 | `pim:hasReferenceDataStatus <http://reference.sst-lci.net/rdl/state#Status_Approved>` | 三态之一 |
| 责任方与来源 | `pim:hasDescription "依据 JB/T xxxx 维护"` ＋ commit 作者 | 支撑争议追溯 |

**RDL 条目片段（图 `<http://reference.sst-lci.net/rdl/equipment>`，节点命名空间 `…/equipment#`）**

```turtle
@prefix pim:     <http://reference.sst-lci.net/pim#> .
@prefix rdfs:    <http://www.w3.org/2000/01/rdf-schema#> .
@prefix skos:    <http://www.w3.org/2004/02/skos/core#> .
@prefix lci:     <http://ontology.semanticstep.net/lci#> .
# 每个 RDL 模块一个图；引用其它模块的词条时，用那个模块的节点命名空间（§3.3 约定 1/2）
@prefix refeq:   <http://reference.sst-lci.net/rdl/equipment#> .
@prefix refdim:  <http://reference.sst-lci.net/rdl/dim#> .
@prefix refstate: <http://reference.sst-lci.net/rdl/state#> .

refeq:ref_equipment_air_compressor
    a                               pim:ClassifiedReferenceData ;
    rdfs:label                      "空压机"@zh, "air compressor"@en ;
    skos:definition                 "用于产生压缩空气的整机设备；不含真空泵、风机。"@zh ;
    pim:isClassifiedAs              lci:PhysicalObject ;
    pim:hasClassificationDimension  refdim:Dim_EquipmentCategory ;
    pim:hasReferenceDataStatus      refstate:Status_Approved .

refeq:ref_equipment_air_compressor_expl
    a                               pim:ClassifiedReferenceData ;
    rdfs:label                      "防爆型空压机"@zh ;
    pim:isClassifiedAs              lci:PhysicalObject ;
    pim:hasClassificationDimension  refdim:Dim_Prototype ;
    pim:hasReferenceDataStatus      refstate:Status_Approved .
```

**状态与分支的对应（分册 §3.4 的机制化）**

| 状态 | 存放位置 | 可新建引用 | 可被解析 | 实现手段 |
|---|---|---|---|---|
| Draft | `sst-ref-rdl` 的 `draft/<申请单号>` 分支 | 否（网关拒绝） | 仅评审环境 | `Stage.Commit(ctx, msg, "draft/…")`；`master` 不含该节点 |
| Approved | `master` | 是 | 是 | `Dataset.SetBranchCommit(ctx, hash, "master")` 由评审通过后触发 |
| Deprecated | `master`（保留）＋ `pim:replaces` 指向新条目 | 否（网关拒绝新引用） | 是（历史报文可解析） | 规则引擎的 R-04'/状态检查 |

状态变更必须留下 commit，即分册"任何状态变更须留痕、不得由个人直接改写生产库"的技术形态：`Repository.Log` 与 `CommitDetails` 给出作者、时间与影响图。

### 4.4 分类维度与互斥（分册 §4.3 的可校验化）

互斥判定不能靠自然语言约定，须有可计算的分组：在 `rdl/dim` 模块为每个分类维度建一条 RDI，可作分类的 RDI 用 `pim:hasClassificationDimension` 声明所属维度。规则引擎据此检查"同一实例在同一维度上至多一条分类"。

粒度规则的执行方式：接收方若能用更粗一条分类完成检索、比对与验收，则提示级发现（不阻断入库），并纳入 `exchange:validation-report` 的定期清理清单。

### 4.5 模板与报文头的等价实现（处置 G-04）

模板以"命名结构＋必填谓词集"的形式登记在 `sst-ref-onto` 的 `tpl` 图：

```turtle
@prefix tpl:      <http://reference.sst-lci.net/tpl#> .
@prefix pim:      <http://reference.sst-lci.net/pim#> .
@prefix lci:      <http://ontology.semanticstep.net/lci#> .
@prefix refstate: <http://reference.sst-lci.net/rdl/state#> .

tpl:Tpl_AssemblyRecord_V3
    a                               tpl:Template ;
    tpl:version                     "3.0" ;
    tpl:targetClass                 lci:Activity ;
    tpl:requiredPredicate           pim:hasClassifiedReferenceData, pim:affects,
                                    pim:hasStartDate, pim:hasEndDate, pim:hasRecordedTime ;
    tpl:optionalPredicate           pim:hasConstraint, pim:hasRole ;
    tpl:status                      refstate:Status_Approved .
```

报文头图使用 `exch` 词汇，是分册 §7.2"打包时须附 RDL 快照标识与模板版本号，缺项按不合格处理"的落点：

```trig
# 图 IRI：<http://reference.sst-lci.net/exchange/header>；节点命名空间：exch:
<http://reference.sst-lci.net/exchange/header> {
  exch:payload_PKG-20261119-000187
      a                               exch:PayloadHeader ;
      exch:payloadID                  "PKG-20261119-000187" ;
      exch:sourceSystem               "MES-LINE-02" ;
      exch:targetRepository           "mes" ;          # §5.1 单目标约束
      exch:templates                  tpl:Tpl_AssemblyRecord_V3 ;
      exch:rdlSnapshot                "b58:4Yt3Kp…" ;   # RDL 仓库 commit hash
      exch:ontologySnapshot           "b58:9mQvZ2…" ;   # sst-ref-onto commit hash
      exch:createdAt                  "2026-11-19T09:12:03+08:00"^^xsd:dateTime .
}
```

---

## 5　交换机制实现

### 5.1 语义包的物理形态

一个语义包＝一个 TriG 文件＝一个 Stage。图布局规则固定为**一张报文头图 + 一至多张业务图**（业务图与 §3.4 的 Dataset 划分一一对应，例：`mes/asset`、`mes/activity`、`mes/test-result`）：

| NamedGraph（TriG 图） | 内容 | 是否随包发出 |
|---|---|---|
| `exch:header` 词汇（图 IRI `…/exchange/header`） | 报文头：包 ID、源系统、**目标仓库**、模板版本、RDL/本体快照、生成时间 | 是（必需） |
| `sst-inst:<system>/<domain>`（1..N 张） | 本批技术事实主体（实例层三元组），每图对应目标仓库的一个 Dataset | 是 |
| 约束与文档引用图 | 可归入上述业务图；仅当需单独分发时拆为 `<domain>-constraints` 图 | 按需 |
| RDI 词条 | 只以 IRI 出现，正文一律不打包 | **否**（R-06） |

完整实例见附录 C（示例 A 为 mes 包，示例 B 为 crm 包）。

一条不可变通的约束：**一个语义包只写入一个仓库**。报文头声明 `exch:targetRepository`，包内全部业务图的 `<system>` 段必须等于该仓库名（如 `http://data.acme.net/mes/…`）；混域需求（一次交付批次同时含 CRM 约束与 MES 履历）由发送方拆为多个包，或由各域仓库之间走 `SyncFrom`。理由：`Stage.Commit` 的绑定目标单一（`LinkToRepository` 只能指向一个 Repository），一个临时 Stage 无法在一次提交中原子写入两个仓库；若强行拆为多次提交，就会引入"一半成功一半失败"的部分入库状态。

选择 TriG 而非 Turtle 的原因是硬性的：`Stage.RdfWrite(w, sst.RdfFormatTurtle)` 只输出第一个图，只有 `RdfFormatTriG` 支持多图单文件。

### 5.2 入库路径（网关侧完整骨架）

```go
package gateway

import (
    "bufio"
    "context"
    "os"

    "github.com/semanticstep/sst-core/sst"
    _ "github.com/semanticstep/sst-core/vocabularies/dict" // 注册内建本体与字典
    "github.com/semanticstep/sst-core/vocabularies/lci"
    "github.com/semanticstep/sst-core/vocabularies/pim"   // 由 tools/compiler 生成（G-01）
    "github.com/semanticstep/sst-core/vocabularies/rdf"
    "github.com/semanticstep/sst-core/tools/validate"
    "google.golang.org/grpc"
)

// AcceptPayload 受理一个语义包：解析 → 结构校验 → 规则校验 → 提交。
// 任一"错误级"发现即拒绝入库并返回发送方，符合分册 §6.1。
func (g *Gateway) AcceptPayload(ctx context.Context, pkgPath string) (sst.Hash, error) {
    // 1) TriG 解析为临时（ephemeral）Stage，严格模式：语法错误直接终止
    f, err := os.Open(pkgPath)
    if err != nil {
        return sst.HashNil(), err
    }
    defer f.Close()

    pkgStage, err := sst.RdfRead(bufio.NewReader(f), sst.RdfFormatTriG,
        sst.StrictHandler, sst.DefaultTriplexMode)
    if err != nil {
        return sst.HashNil(), err // 语法不合格，不进入后续环节
    }

    // 2) 准备参考数据：把报文头声明的 RDL/本体快照检出为只读 reference stage
    refStages, snapshotOK := g.checkoutSnapshots(ctx, pkgStage) // 校验 exch:rdlSnapshot 是否存在
    if !snapshotOK {
        return sst.HashNil(), ErrMissingSnapshot // 分册 §7.2：缺快照标识按不合格处理
    }

    // 3) 核心库结构校验（rdf:type 存在性、domain/range、功能属性唯一）
    report, err := validate.ValidateAll(pkgStage, refStages...)
    if err != nil {
        return sst.HashNil(), err
    }
    if !report.Passed {
        g.archiveReport(ctx, pkgStage, report) // 校验留档，见 §6.5
        return sst.HashNil(), ErrStructureInvalid
    }

    // 4) 项目规则引擎：R-03/R-04/R-05/R-07/R-08 ＋ 互斥与粒度
    findings := g.ruleEngine.Check(pkgStage, refStages) // 见 §6.4
    if findings.HasError() {
        g.archiveReport(ctx, pkgStage, findings.ToValidateReport())
        return sst.HashNil(), ErrSemanticInvalid
    }

    // 5) 绑定目标仓库并提交（NamedGraph 与其 Dataset 同名 IRI，不存在则新建 Dataset）
    domain := g.targetRepo(pkgStage) // 依据 exch:targetRepository 选择 crm/mes/plm/ops（§5.1 单目标约束）
    if err := pkgStage.LinkToRepository(ctx, domain, sst.DefaultBranch); err != nil {
        return sst.HashNil(), err
    }

    msg := "payload " + payloadID(pkgStage) + " accepted (rdl=" + short(snapshotOf(pkgStage)) + ")"
    commitHash, _, err := pkgStage.Commit(ctx, msg, sst.DefaultBranch)
    if err != nil {
        return sst.HashNil(), err
    }

    // 6) 警告/提示级发现入库但不阻断：登记到 exchange 仓库供人工复核
    if findings.HasWarning() {
        g.registerReviewItems(ctx, payloadID(pkgStage), findings)
    }
    return commitHash, nil
}
```

适配器侧写入的三条硬性编码规范：

1. **幂等写入**：`IBNode.AddStatement` 在三元组已存在时 panic（G-09）。适配器一律使用 `AddStatementAlt`（返回 error），或对已有节点先 `GetObjects(pred)` 判重；重放同一报文因此不会产生重复事实，也不会崩溃。
2. **类型写法**：`node.AddStatement(rdf.Type, lci.Activity)` 使用编译常量；谓语与宾语的 domain/range 由编译器生成的 `ElementInfo` 描述，`validate.DomainAndRange` 可静态核对。
3. **跨仓库引用**：引用 RDI 直接写完整 IRI——`asset.AddStatement(pim.HasClassifiedReferenceData, sst.IRI("http://reference.sst-lci.net/rdl/equipment#ref_equipment_air_compressor"))`。该节点落入 `Stage.ReferencedGraphs`，不随提交复制正文，天然满足 R-06。图级 `NamedGraph.AddImport` 仅用于**同一 Stage/同一仓库**内（如业务图导入本仓库的约束图），不得用来"引用 RDL 仓库"。

### 5.3 系统间定向分发

```go
// MES 只取 CRM 已评审通过的 master 分支，且只取交付物与合同约束两类数据集
ctx := sstauth.ContextWithAuthProvider(context.TODO(), keycloakProvider)

sr, err := sst.OpenRemoteSuperRepository(ctx, "sst-gw.acme.net:443", grpc.WithTransportCredentials(creds))
if err != nil { return err }
crm, err := sr.Get(ctx, "crm")
if err != nil { return err }
mes, err := sr.Get(ctx, "mes")
if err != nil { return err }

err = mes.SyncFrom(ctx, crm,
    sst.WithBranch(sst.DefaultBranch),
    sst.WithDatasetIRIs(
        sst.IRI("http://data.acme.net/crm/deliverable"),
        sst.IRI("http://data.acme.net/crm/contract-constraint"),
    ))
```

要点：

- `SyncFrom` 只由 `LocalFullRepository` 与 `RemoteRepository` 实现；`WithDatasetIRIs` 会自动把被引用（import）的数据集一并纳入闭包，因此 RDL 依赖不会被漏传。
- 分支选择即环境隔离：生产只同步 `master`，预发布同步 `staging/*`。测试数据不得进入 `master`。
- 组织间（非同一 SuperRepository）的交换不走 `SyncFrom`，走 §5.1 的 TriG 报文 + §5.2 的受理路径。
- 边缘只读节点（无历史需求）若采用 `LocalBasic/LocalFlat`，只能靠文件分发（G-07）：`stage.WriteSstFilesDirectory(dir)` 产出 `.sst` 目录，或对单图 `repo.ExtractSstFile(ctx, ngRevision, w)`。

### 5.4 查询与消费

```go
// 0) 取得当前 master 的工作区（图 IRI 不带尾部 #，见 §3.3 约定 1）
ds, err := mes.Dataset(ctx, sst.IRI("http://data.acme.net/mes/serial-batch"))
if err != nil { return err }
stage, err := ds.CheckoutBranch(ctx, sst.DefaultBranch, sst.DefaultTriplexMode)
if err != nil { return err }

// 1) 全文/结构化检索：按序列号找资产
q := bleve.NewTermQuery("SN-UNIT-202611001")
q.SetField("literal") // 默认派生字段：mainType / graphID / label / literal
res, err := mes.Bleve().SearchInContext(ctx, bleve.NewSearchRequestOptions(q, 20, 0, false))

// 2) 命中后回到图，遍历其分类、角色、约束与文档引用
ng := stage.NamedGraph(sst.IRI("http://data.acme.net/mes/serial-batch"))
asset := ng.GetIRINodeByFragment("unit_0001")
for _, cls := range asset.GetObjects(pim.HasClassifiedReferenceData) {
    log.Info("classification", zap.Stringer("iri", cls.(sst.IRI)))
}

// 3) 反向：哪些制造活动作用于该资产（分册"以资产实例为 key 回流"）
// IBNode.ForAll 会同时遍历正向三元组（本节点为主语）与逆向三元组（本节点为宾语）：
// 逆向时回调参数 s/p 为三元组的主语与谓语，o 为本节点（见 sst/ibnode.go 中 ForAll 的叙述）。
var causes []sst.IBNode
err = asset.ForAll(func(_ int, s, p sst.IBNode, o sst.Term) error {
    if o == sst.Term(asset) && p.Is(pim.Affects) { // 命中逆向三元组：某活动的 affects 指向本资产
        causes = append(causes, s)
    }
    return nil
})
if err != nil { return err }

// 3b) 备选写法：图大且已知候选图时，先由 Bleve 缩小活动集，再在活动图上逐节点比对宾语
// （避免对单个节点做全量逆向遍历；两者结果等价，以图规模决定用哪一个）
actNG := stage.NamedGraph(sst.IRI("http://data.acme.net/mes/activity"))
err = actNG.ForIRINodes(func(n sst.IBNode) error {
    for _, o := range n.GetObjects(pim.Affects) {
        if o == sst.Term(asset) {
            causes = append(causes, n)
        }
    }
    return nil
})
if err != nil { return err }
```

> [!TIP]
> 派生文档字段决定检索体验。默认 `defaultderive.DeriveInfo()` 覆盖 `mainType/graphID/label/literal`；本方案要求为 `sst-inst:*` 图追加 `identifiedBy`、`classification`、`businessState` 三个字段，通过自定义 `sst.SSTDeriveInfo{DerivePackageName, DerivePackageVersion, DefaultIndexMapping, DeriveDocuments}` 的 `DeriveDocuments` 回调实现，并统一在服务级 `RepositoryServerConfig.DeriveInfo` 注册（G-08）。

跨系统关联查询（工单↔订单）不建中间表：双方都用 `pim:identifiedBy "ORD-20261012-003"` 记录同一外部标识，查询即在两个仓库的 Bleve 结果上做标识合并，语义层不复制订单对象。

### 5.5 文档与原文引用

分册只要求 `hasLocation`，但移交验收需要证据留档。约定两级：

| 场景 | 做法 | API |
|---|---|---|
| 常态 | 只写引用地址：`crm://doc/ORD-…pdf`、`mes://workorder/WO-…` | `pim.HasLocation` 字面值 |
| 交付验收/争议 | 把原文快照存入 `exchange` 仓库，节点上补 `exch:archivedDocument "<hash>"` | `repo.DocumentSet(ctx, "application/pdf", bufio.NewReader(file))` → `Hash`；读取 `repo.Document(ctx, hash, w)` |

原文入库不违反 R-06：R-06 禁止的是**术语定义正文**进报文，文档原文是业务证据，走 Document Vault（内容寻址，天然去重）。

### 5.6 序列化与传输落地（处置 G-03）

| 通道 | 载荷 | 生成方式 | 消费方 |
|---|---|---|---|
| 批量基线移交 | TriG（`.trig`）或 `.sst` 目录 | `Stage.RdfWrite(w, sst.RdfFormatTriG)` / `WriteSstFilesDirectory` | 外部 RDF 工具、离线校验器 |
| 组织内增量推送 | JSON-LD（消息队列） | 网关内置 `trig2jsonld`：TriG→三元组数组→按 `@context`（命名空间前缀表取自 `sst.NamespaceToPrefix`）压缩输出 | CRM/MES 现有消费者 |
| 对外互认导出 | RDF/XML | 同一转换器的第二条输出路径 | 需与 Jena/rdf4j 系统互认时 |

转换器只读语义层、不回写，避免双写不一致。**两种序列化在语义上等价**由同一份 TriG 保证：模板与规则一律作用于 TriG 解析结果，禁止为 JSON-LD 单独扩展谓词结构。

### 5.7 高频场景旁路（分册 §7.3）

| 数据类型 | 通道 | 语义层入库节奏 | 说明 |
|---|---|---|---|
| 报工流水、工位心跳 | MES 原生 API/Kafka | 不入库 | 语义层不承担事务级吞吐 |
| 订单状态变更 | CRM 原生事件 | 不入库 | 只有关键技术事实进 Constraint |
| 完工移交、质保生效 | 事件＋定时汇总 | 每班次/每日一个语义包 | 以资产实例为 key |
| 出厂测试记录 | 批次汇总 | 每批次一个语义包 | `IndirectProperty` + 单位 RDI |
| 设计变更发布 | PLM 变更单触发 | 变更批准即一个基线语义包 | 附带 `plm/change` 引用 |

---

## 6　一致性校验与质量保障

### 6.1 校验分级与执行点

| 级别 | 分册判定内容 | 执行位置 | 处置动作 |
|---|---|---|---|
| 错误 | 元模型类非法、RDI 不可解析、分类目标不匹配、必填字段缺失 | `validate.ValidateAll` 与规则引擎（`Commit` 之前） | 拒绝入库，返回发送方；发现项写入 `exchange:validation-report` |
| 警告 | 分类粒度偏离、疑似互斥分类、时间字段重叠 | 规则引擎（同一轮，不同严重度） | 入库，登记至人工复核队列，`exch:needsReview` 标记 |
| 提示 | 可更粗一级分类、冗余约束声明 | 基线冻结前的全库扫描 | 入库，纳入定期清理清单 |

关键约定：**分级决定处置而不只是措辞**。因此规则引擎的输出必须带机器可读的 severity，而不是只依赖日志文本。

### 6.2 规则→实现映射

| 规则 | 判定表达式 | 实现者 | 说明 |
|---|---|---|---|
| R-01 | `rdf:type` 宾语 ∈ 概念层类集（`lci`/`pim`，且 `ElementInfo.IsClass()`） | 编译器＋`validate.KindRdfType` | RDI 出现在宾语位时由 R-04 拓下 |
| R-02 | 不存在 `rdf:type pim:Customer`、`…Order`、`…WorkOrder` 类节点 | 规则引擎 | 商务概念只能以角色/约束/文档出现 |
| R-03 | 实例节点 `GetObjects(pim.HasClassifiedReferenceData)` 没有至少一条 | 规则引擎（形状 `sh:minCount 1`） | 涵盖 PhysicalObject/Activity/PartyRole/Constraint |
| R-04 | `rdf:type` 宾语 IRI 的前缀不属于 `http://reference.sst-lci.net/rdl/*` | 规则引擎 | RDI 是实例不是类 |
| R-05 | 对每条分类 `c`：`c pim:isClassifiedAs t`，且实例的 `rdf:type` 是 `t` 或其子类（`ElementInfo.SubtypeOf()` 闭包） | 规则引擎 | 跨类挂载判错 |
| R-05' | 同一实例在`pim:hasClassificationDimension` 同一维度上至多 1 条分类 | 规则引擎 | 分册 §4.3 互斥 |
| R-06 | 报文中不含带 `rdfs:label`/`skos:definition` 的 RDI 节点 | 打包器 + 受理校验 | `exch:rdlSnapshot` 缺失同样拒收 |
| R-07 | `pim:identifiedBy` 宾语必须为字面值；`pim:hasClassifiedReferenceData` 宾语必须为 IRI | 类型系统 + 规则引擎 | 误用则写入失败或判错 |
| R-08 | 业务实例必含 `pim:hasBusinessState` 与 `pim:hasRecordedTime` | 规则引擎 | 基线比对与追溯的前提 |
| T-01 | `lci:Activity` 必含 `hasStartDate`/`hasEndDate`/`affects` | 规则引擎（模板 `tpl:requiredPredicate`） | 来自 §4.5 模板注册表 |
| T-02 | `pim:IndirectProperty` 必含 `relatesTo`/`hasValue`/`hasUnitOfMeasure`，且单位为 `rdl/unit` 或 `qau:*` | 规则引擎 | 可计算前提 |
| S-01 | 引用的 RDI 状态为 `Approved`（非 `Deprecated`/`Draft`） | 规则引擎（读 `pim:hasReferenceDataStatus`） | 对应分册 §3.4 |

### 6.3 形状库的维护与双出口（处置 G-02）

形状仍以分册 §6.2 的 SHACL 形式写为一份 `shapes.ttl`，存于 `sst-ref-onto` 仓库的 `shape` 图（词汇由 `vocabularies/sh` 提供，含 `sh:NodeShape`、`sh:PropertyShape`、`sh:targetClass`、`sh:path`、`sh:minCount`、`sh:nodeKind`、`sh:in`、`sh:severity`）：

```turtle
shape:PhysicalObjectShape
    a sh:NodeShape ;
    sh:targetClass <http://ontology.semanticstep.net/lci#PhysicalObject> ;
    sh:property [ a sh:PropertyShape ;
        sh:path  <http://reference.sst-lci.net/pim#hasClassifiedReferenceData> ;
        sh:minCount 1 ;
        sh:nodeKind sh:IRI ;
        sh:severity sh:Violation ] ;
    sh:property [ a sh:PropertyShape ;
        sh:path  <http://reference.sst-lci.net/pim#identifiedBy> ;
        sh:minCount 1 ;
        sh:severity sh:Violation ] .
```

**一份形状，两处执行**：

| 出口 | 执行器 | 用途 |
|---|---|---|
| 内部 | 规则引擎按映射表将 `targetClass/path/minCount/nodeKind/in` 翻译为 Go 检查项（启动时从 `shape` 图加载，形状版本写入报告） | 生产门禁 |
| 外部 | `shapes.ttl` 直接交给 pyshacl/Jena 校验器 | 跨组织互认、标准符合性审计 |

> [!WARNING]
> 不得使用 `validate.ValidateStage` 作为门禁：现版本它只调用 `ExtractShapes` 并打印形状统计，生成的 `sh:ValidationReport` 中 `sh:Conforms` 恒为 `false`。这一点必须在项目技术台账中记为待改进，并向核心库提 issue。

### 6.4 规则引擎代码骨架

```go
// Check 对语义包 Stage 执行项目语义规则；refStages 提供 RDL 与概念层。
func (e *Engine) Check(pkgStage sst.Stage, refStages []sst.Stage) Findings {
    var f Findings

    // 预先建立 RDI 索引：IRI -> (isClassifiedAs, state, dimension)
    rdi := e.loadReferenceData(refStages)

    for _, ng := range pkgStage.NamedGraphs() {
        if ng.IsReferenced() || isHeaderGraph(ng) {
            continue
        }
        ng.ForAllIBNodes(func(ib sst.IBNode) error {
            mainType := ib.TypeOf() // 概念层主类
            if mainType == nil {
                f.Error(RdfTypeMissing, ng, ib)          // R-01
                return nil
            }
            if e.isRDINode(mainType) {                   // R-04
                f.Error(RDISUsedAsClass, ng, ib)
                return nil
            }
            if !e.isMetamodelClass(mainType) {           // R-01 / R-02
                f.Error(IllegalMetamodelClass, ng, ib)
                return nil
            }

            classifications := ib.GetObjects(pim.HasClassifiedReferenceData)
            if needsClassification(mainType) && len(classifications) == 0 {
                f.Error(MissingClassification, ng, ib)   // R-03
            }

            dims := map[sst.IRI]int{}
            for _, c := range classifications {
                ci, ok := c.(sst.IBNode)
                if !ok {
                    f.Error(ClassificationObjectNotIRI, ng, ib) // R-07
                    continue
                }
                entry, found := rdi.Lookup(ci.IRI())
                if !found {
                    f.Error(UnresolvableRDI, ng, ib)             // 错误级：退回发送方
                    continue
                }
                if entry.State != StateApproved {
                    f.Error(ReferenceDataNotApproved, ng, ib)    // S-01
                }
                if !e.compatible(mainType, entry.IsClassifiedAs) {
                    f.Error(ClassificationTargetMismatch, ng, ib) // R-05
                }
                dims[entry.Dimension]++
            }
            for d, n := range dims {                             // R-05'
                if n > 1 {
                    f.Warning(MutuallyExclusiveClassifications, ng, ib, d)
                }
            }

            if needsStateAndTime(mainType) {
                if len(ib.GetObjects(pim.HasBusinessState)) == 0 ||
                    len(ib.GetObjects(pim.HasRecordedTime)) == 0 {
                    f.Error(MissingStateOrTime, ng, ib)            // R-08
                }
            }
            return nil
        })
    }
    return f
}
```

要点：`ForAllIBNodes` + `GetObjects` + `TypeOf` + `Is/IsKind` 是核心库提供的遍历手段；`compatible()` 的子类闭包可直接复用编译期信息：

```go
func (e *Engine) compatible(instanceType, allowed sst.ElementInformer) bool {
    if allowed == nil {
        return false
    }
    if instanceType.VocabularyElement() == allowed.VocabularyElement() {
        return true
    }
    for _, sup := range instanceType.SubtypeOf() { // 沿 rdfs:subClassOf 上行
        if e.compatible(sup, allowed) {
            return true
        }
    }
    return false
}
```

### 6.5 校验结果留档

分册 §6.3 要求留档包含**校验时间、形状版本与判定明细**，`validate.ValidateReport` 自带 `Passed/Kinds/Findings/Generated`，本项目扩展为：

| 留存字段 | 来源 |
|---|---|
| payloadID / 源系统 / RDL 快照 | 报文头 `exch:*` |
| 校验时间 | `report.Generated` |
| 形状版本 | `shape` 图 commit hash |
| 规则版本 | 规则引擎二进制的构建哈希（启动时自描述） |
| 判定明细 | `report.Findings` 逐项（图、节点、谓语、级别） |
| 可读文本 | `report.FormatHumanReadable()` |

存储形式为两份：JSON 报告经 `DocumentSet(ctx, "application/json", …)` 入库，得到内容寻址哈希；同时在 `exchange:validation-report` 图写入节点，包含 `exch:payloadID`、`exch:reportDocument <hash>` 与结论三元组，保证可检索。

### 6.6 两个执行时机

```mermaid
flowchart LR
    A["发送方适配器的预校验"] --> B["网关入库前校验<br/>单包：结构+分类可解析"]
    B -->|错误| X["拒收，回送明细"]
    B -->|通过/警告| C["Commit 到业务仓库"]
    C --> D["基线冻结前校验<br/>整批：跨包一致性/状态时序"]
    D -->|冲突| E["开 staging/* 分支修正后重冻"]
    D -->|通过| F["打 baseline 分支 + 导出 TriG 报文"]
```

基线冻结前必须发现而单包无法发现的典型冲突：同一资产在两份包中分类不同、活动起止时间重叠、同一 `identifiedBy` 对应两个实例。这些检查在全库 Stage（`repo.CheckoutCommit` 取得基线快照）上执行。

### 6.7 质量度量

| 指标 | 定义 | 阈值（上线首年） |
|---|---|---|
| 报文一次通过率 | 无错误级发现的包数 / 总包数 | ≥ 95% |
| RDI 解析失败率 | `UnresolvableRDI` / 总分类引用数 | ≤ 0.1% |
| 互斥警告收敛周期 | 警告产生至清理完毕的天数 | ≤ 30 |
| 基线可比对率 | 能回放到已登记 RDL 快照的报文占比 | 100%（硬指标） |

---

## 7　安全、权限与审计

### 7.1 认证链路

```go
srv, err := sst.NewSuperServer(&sst.RepositoryServerConfig{
    RepoDir:    "/data/sst-enterprise",
    Issuer:     "https://keycloak.acme.net/realms/sst-lci", // 真实 issuer 时自动开启 PerRepoAuth
    ClientID:   "sst-exchange",
    ServerCert: &tlsCert,
    DeriveInfo: deriveriveInfo(),                            // 自定义派生，见 §8.3
    Verbose:    false,
})
// 客户端侧：ctx 携带 OIDC token
ctx := sstauth.ContextWithAuthProvider(context.TODO(), &KeycloakProvider{Token: accessToken})
```

- 传输：gRPC + TLS（`ServerCert`）；开发环境方可使用 `insecure.NewCredentials()`。
- 身份：`sstauth` 包内的 OIDC 验证器定期刷新 verifier（`authoids.go`），客户端按仓库受众取 token（`<clientID>#<repoName>`）。

### 7.2 授权矩阵

| 角色 | `sst-ref-rdl` | `sst-ref-onto` | crm/mes/plm/ops | exchange | SyncFrom |
|---|---|---|---|---|---|
| 适配器服务账号 | Admin/ReadOnly | ReadOnly | ReadWrite | ReadOnly | 不允许 |
| 交换网关 | ReadOnly | ReadOnly | ReadWrite | ReadWrite | 允许 |
| RDL 管理员 | Admin | ReadOnly | ReadOnly | ReadOnly | 不允许 |
| 本体/模板评审员 | ReadOnly | ReadWrite（仅 `draft/*`） | ReadOnly | ReadOnly | 不允许 |
| 审计员 | ReadOnly | ReadOnly | ReadOnly | ReadOnly | ReadOnly |
| AI 助手（MCP） | ReadOnly | ReadOnly | ReadOnly | ReadOnly | 不允许 |

权限级别直接用 `sstauth.AccessMode` 四值（`None/ReadOnly/ReadWrite/Admin`）；写权限不含仓库管理操作（建分支等需 Admin），因此适配器无法改写 `master` 基线。

### 7.3 RDL 治理的流程约束

| 动作 | 执行者 | 技术手段 |
|---|---|---|
| 新建词条 | 领域工程师 | `Commit(ctx, msg, "draft/REQ-0231")` |
| 评审与批准 | 至少两名（申请人与批准人不同） | `SetBranchCommit(ctx, hash, "master")`；作者不一致由 `CommitDetails.Author` 证明 |
| 退役 | RDL 管理员 | 新增替代条目 + `pim:replaces`，旧条目状态改为 `Deprecated`，**不删除** |
| 报文引用检查 | 网关 | S-01 规则，仅允许 `Approved` |

### 7.4 审计与取证

| 问题 | 回答手段 |
|---|---|
| 谁在何时改了什么 | `Repository.Log(ctx, nil, nil)` + `CommitDetails`（作者、时间、消息、影响图） |
| 具体改了哪条三元组 | `Dataset` 层面的 NamedGraphRevision diff（CLI `<dataset>.diff h1 h2`） |
| 当时术语是什么含义 | `exch:rdlSnapshot` 定位 RDL commit，`CheckoutCommit` 回放 |
| 报文原样 | `exchange/payload-archive` 中的 TriG 文档哈希 |
| 同步发生过什么 | `SyncFrom` 自动记录的同步日志与受影响数据集 |

### 7.5 容量与备份

- 仓库配额：`sst.ErrQuotaExceeded`，按仓库设定，避免单一源系统刷屏占满存储。
- 备份：BBolt 主库 + Bleve 目录 + Document Vault 整目录快照；一致性靠“先停写、后快照”或基线 commit 后快照。
- 可重建：Bleve 不是事实源，`Repository.RebuildBleveIndex()` 可从数据重建（Remote 仓库不支持，属服务端操作）。

---

## 8　部署与运维

### 8.1 部署拓扑

```mermaid
graph TB
    subgraph DMZ1["企业内网·源系统区"]
        CM["CRM DB"]; MM["MES DB"]; PM["PLM DB"]
    end
    subgraph DMZ2["适配区（半信任）"]
        A1["crm-adapter"]; A2["mes-adapter"]; A3["plm-adapter"]; A4["step-bridge"]
    end
    subgraph CORE["语义区（核心）"]
        GW["sst-exchange-gateway ×2（主备）"]
        SS["sst-server（SuperRepository, gRPC/TLS）"]
        KC["Keycloak OIDC"]
        MON["监控/告警/日志"]
    end
    subgraph EXT["外部/边缘"]
        EDGE["现场只读节点（.sst 目录）"]
        PART["合作方（TriG 报文）"]
        AI["AI 助手（MCP stdio）"]
    end
    CM-->A1; MM-->A2; PM-->A3; PM-->A4
    A1-->GW; A2-->GW; A3-->GW; A4-->GW
    GW-->SS; KC-.token.->GW; KC-.token.->SS; SS-->MON
    SS-.SyncFrom.->SS
    SS-.WriteSstFilesDirectory.->EDGE
    GW-.TriG.->PART
    AI-.MCP tools.->SS
```

### 8.2 进程清单

| 进程 | 实例 | 职责 | 关键配置 |
|---|---|---|---|
| `sst-server` | 1–2 | SuperRepository gRPC 服务 | `RepoDir/Issuer/ClientID/ServerCert/DeriveInfo` |
| `sst-exchange-gateway` | 2（主备） | 报文受理、校验、提交、分发、导出 | 规则引擎版本、RDL 快照基准 |
| `crm/mes/plm-adapter` | 各 1 | 源系统→语义包 | 拉取窗口、批次大小、重试 |
| `step-bridge` | 1 | AP242/P21 ↔ 引用登记 | 几何不进语义层 |
| `keycloak` | 1–2 | OIDC 与受众管理 | realm `sst-lci`，每仓库一 client |
| `sst-monitor` | 1 | 指标、队列、同步健度 | 同步滞后与校验失败率告警 |

### 8.3 索引派生配置

```go
func deriveriveInfo() *sst.SSTDeriveInfo {
    base := defaultderive.DeriveInfo() // 默认字段：mainType/graphID/label/literal
    return &sst.SSTDeriveInfo{
        DerivePackageName:    "acme-derive",
        DerivePackageVersion: "v3", // 版本变化会触发全量重建
        DefaultIndexMapping:  base.DefaultIndexMapping,
        DeriveDocuments: func(r sst.Repository, g sst.NamedGraph) (string, map[string]any, []query.Query, error) {
            if !isDomainGraph(g.IRI()) { // 字典/本体图不入业务索引
                return "", nil, nil
            }
            docs := map[string]any{}
            // 将 identifiedBy / 分类 / 状态 / 活动起止时间写入自定义字段
            …
            return g.IRI().String(), docs, nil, nil
        },
    }
}
```

说明：属于 SuperRepository 的单个仓库无法调 `RegisterIndexHandler`（`ErrNotAvailable`），因此派生配置统一在服务级传入；`DerivePackageVersion` 改变时服务端会重建整个索引，生产变更需安排在同步低峰。

### 8.4 性能与可靠性

| 目标 | 手段 | 机制根据 |
|---|---|---|
| 少传 | `WithDatasetIRIs` + `WithBranch` | 同步仅传增量，依赖闭包自动补齐 |
| 不阻主流程 | Bleve 异步批量更新 | `localFullRepository` 的 `bleveIndexUpdater` 与分支门控重索引 |
| 大载荷 | gRPC 双向流 | `SyncTo/SyncFrom` 流式传输桶数据 |
| 写入原子 | BBolt 事务 | 单次 `Commit` 为一个事务边界 |
| 幂等 | 内容寻址哈希 + `AddStatementAlt` | 重复同步不产生重复数据 |
| 回退 | `CheckoutCommit` / `CheckoutRevision` | 任意历史基线可回放 |
| 可审计 | `Repository.Log` + `CommitDetails` | 含同步日志 |
| 前置拦截 | 网关先校验后 `Commit` | 核心库无公开的 pre-commit 钩子（`repoConfig.preCommitCondition` 为内部字段，仅供 Bleve 约束），因此门禁必须建在服务层 |

### 8.5 运维入口

```text
sst > openremotesuperrepository sst-server.acme.net:443
sst > sr1.get mes
sst > r1.log -v
sst > r1.query "classification:air_compressor" --limit 20
sst > s1.validate -o /tmp/report.txt
sst > s1.commit "baseline 2026-11-19 frozen" baseline/20261119-01
sst > s1.trig
sst > r1.syncfrom r2 master
sst > importp21 /data/plm/assy_0001.stp
sst > g1.exportap242xml /data/out/assy_0001.xml
```

MCP 工具（`mcp/cmd/server.go` 实际注册 26 个）供 AI 助手使用：`open_remote_repository`、`repository_sync_from`、`repository_datasets`、`dataset_checkout_branch`、`dataset_commit_details_by_branch`、`stage_named_graphs`、`stage_trig`、`stage_validate`、`stage_commit`、`repository_document_get/set` 等。运维约定：**AI 会话不得对 `master` 提交**（`stage_commit` 只允许目标为 `draft/*`），由客户端 token 的 AccessMode 保证。

---

## 9　PLM / STEP 边界与几何通道

分册 §1.2 明确几何与拓扑由 STEP 系列承担，因此语义层与 STEP 通道严格分工：

| 内容 | 通道 | 实现 |
|---|---|---|
| 产品定义、设计结构、规格与变更 | 语义层（`plm` 仓库） | `lci:PhysicalObject`/`lci:ArrangedIndividual` + `sst-ref` 分类 |
| 三维几何、拓扑、PMI | STEP AP242 | `step/p21.Parse`、`step/ap242xmlimport`、`step/ap242xmlexport`；汇出用 CLI `importp21`/`exportap242xml` |
| 几何与资产的关联 | 语义层只存引用 | `Document` 节点：`<http://reference.sst-lci.net/rdl/document#Document_3DModel>` + `pim:hasLocation "plm://cad/assy_0001.step"` + `exch:archivedDocument <hash>` |
| AP242 术语的语义表示 | 概念层既有词汇 | `vocabularies/sso`（AP242 领域模型，798 项）、`vocabularies/rep`（10303 表示模式），均部分以 `lci` 为父类 |

```mermaid
sequenceDiagram
    participant PLM
    participant BRIDGE as step-bridge
    participant GW as 网关
    participant SEM as 语义层
    participant MES
    PLM->>SEM: 产品定义（设计 BOM/规格）语义包
    PLM->>BRIDGE: AP242 源文件
    BRIDGE->>SEM: 登记 Document 引用 + 哈希（不传几何正文）
    SEM->>MES: SyncFrom master（产品定义 + 引用）
    MES->>SEM: 制造活动/实测值/返工语义包（以资产实例为 key）
    SEM->>PLM: 完工与偏差回送（基线比对报告）
```

> [!NOTE]
> 为什么不把几何直接写入语义层：一是 `rep`/`sso` 词汇虽已内建，但三元组量级比结构化 CAD 文件高若干个数量级，与分册 §7.3 的“语义层免于事务级吞吐压力”相悖；二是 STEP 已有成熟的基线与单位约定，双轨存储会引入不一致风险。

---

## 10　实施路线图

五个阶段，每阶段有**退出条件（Gate）**，未达 Gate 不得进入下一阶段——原因是后一阶段的工作量强依赖前一阶段的产物稳定性。

```mermaid
graph LR
    P0["P0 语义基座<br/>pim/tpl/shape 编译"] --> P1["P1 RDL 冷启动<br/>8 模块 + 治理流程"]
    P1 --> P2["P2 模板与网关受理<br/>规则引擎 R-01~R-08"]
    P2 --> P3["P3 适配器与定向分发<br/>CRM/MES/PLM 主链路"]
    P3 --> P4["P4 检索互认与运维固化<br/>索引 + SHACL 对外 + AI 值守"]
    P1 -.并行.-> P4a["P4x STEP 通道<br/>p21/AP242 引用登记"]
    P3 -.并行.-> P4a
```

### 10.1 阶段划分

| 阶段 | 主要任务 | 交付物 | Gate（验收标准） |
|---|---|---|---|
| **P0 语义基座**<br/>（硬前置） | ① 依附录 B 编写 `pim.ttl`/`tpl.ttl`/`shape.ttl`；② 放入 `sst-ontologies`（开发期可 `os.DirFS` 本地目录）；③ `go run ./tools/compiler` 生成 `vocabularies/pim`、`vocabularies/tpl`、`vocabularies/sh` 保持；④ 建 `sst-ref-onto` 仓库并导入三图；⑤ 建立命名空间注册表（§3.3） | `vocabularies/pim/vocabulary.go`；`sst-ref-onto` 仓库基线 commit；命名空间注册表 | `go build ./...` 通过；`sst.NamespaceToPrefix("http://reference.sst-lci.net/pim#")` 返回 `pim`；测试中 `node.Is(pim.PartyRole)`、`IsKind(lci.PhysicalObject)` 可编译；编译器对 `pim` 的 domain/range 生成完整（`ElementInfo` 无空项） |
| **P1 RDL 冷启动** | ① 建 `sst-ref-rdl` 与 8 个模块图（`role/equipment/activity/property/constraint/document/state/unit/dim`）；② 按分册表 4 八项元数据录入首批词条；③ 三态与分支流程（§4.3）落地；④ 用 CLI/MCP 搭治理工作台（草稿提交→评审→`SetBranchCommit` 到 `master`） | RDL 首批 Approved 词条；`draft/*`→`master` 治理手册；`rdl/dim` 维度清单 | `validate.ValidateAll(rdlStage, ontoStage)` 零错误级发现；每条可作分类的 RDI 均有 `isClassifiedAs` 与维度；随机抽 20 条，建模人仅凭 `label/definition/isClassifiedAs` 即可判定适用性（分册 §5 四问） |
| **P2 模板与网关受理** | ① 固化 3 个模板（装配记录 / 出厂试验 / 合同约束-交付物）；② TriG 打包器（含报文头图 + 快照标识）；③ 规则引擎实现 R-01～R-08 与 T-01/T-02/S-01（§6.4）；④ 校验报告留档 `exchange` | `sst-exchange-gateway` 服务；规则引擎单元测试集；报文头校验器 | 40 份样例报文（含 20 份故意违规）：错误级 100% 拦截且拒绝原因可读，警告级 0 误拒；同一报文重放 3 次，`Commit` 结果幂等（G-09 验证）；缺 `rdlSnapshot`/`templates` 的报文一律拒收 |
| **P3 适配器与定向分发** | ① `crm-adapter`（客户→`PartyRole`、订单→`Constraint`）；② `mes-adapter`（工单/活动/实测值/返工）；③ `plm-adapter`（产品定义与变更引用）；④ `SyncFrom` 定向分发作业与调度；⑤ 边缘节点 `.sst` 文件分发链路 | 三个适配器；分发作业清单；一个真实批次的端到端链路 | 跨系统关联查询「工单↔订单」仅凭 `pim:identifiedBy` 命中，映射表为零；一个交付批次从 PLM 发布→MES 制造→CRM 质保生效全链路走通；`Repository.Log` 可还原每个技术事实的写入人与 commit |
| **P4 检索、互认与运维固化** | ① 自定义 `SSTDeriveInfo` 追加 `identifiedBy/classification/businessState` 字段；② 对外查询 API；③ SHACL 形状与外部校验器对同一批报文做一致性比对（§6.3）；④ 值守手册（CLI + MCP，AI 会话限 `draft/*`）；⑤ 容量、备份与回放演练 | 派生索引包 `acme-derive/v3`；互认比对报告；运维手册 | 三类查询（序列号 / 分类 / 状态）P95 < 500 ms；与外部 SHACL 校验器对同一 200 份报文的结论一致率 100%（差异项逐条归因）；`CheckoutCommit` 可完整回放任一历史基线并复现校验结论 |
| **P4x STEP 通道**（可与 P1/P3 并行） | `step-bridge` 登记 AP242/P21 文件引用与哈希；不将几何三元组写入语义层 | 引用登记规范；`importp21`/`exportap242xml` 作业 | 语义层内几何正文为零；每个 `Document` 节点均可解析到源文件或 Vault 哈希 |

### 10.2 工作量分布（供评审据此排期）

| 来源 | 占比估计 | 说明 |
|---|---|---|
| 直接复用 sst-core | ≈ 45% | 存储、版本、同步、认证、检索、STEP 解析均现成（§2.1） |
| 项目自研（规则引擎、网关、适配器、转换器） | ≈ 40% | 缺口 G-02/G-03/G-04/G-05 全部落在服务层 |
| 本体与 RDL 内容工作 | ≈ 15% | G-01 的 `pim.ttl` 编写与编译；RDL 词条治理是长期成本 |

> [!WARNING]
> P0 若被跳过而采用"临时用 `sst.IRI` 字符串常量书写谓词"的降级做法，将同时失去编译期拼写检查、`ElementInfo` 的 domain/range 信息与 `AsIs_*/AsKind_*` 标记方法，导致 §6.4 规则引擎中 R-01/R-05 需要硬编码 IRI 白名单。该降级只允许出现在 P0 期间的原型演示，**不得进入 P2**。

---

## 11　风险清单

| 编号 | 风险 | 触发条件 | 影响 | 应对（含机制根据） | 责任角色 | 监测指标 |
|---|---|---|---|---|---|---|
| RK-01 | `pim` 词汇包未落地（G-01） | `sst-ontologies` 无法引入新本体，或本体编译失败 | 全案阻塞：分册表 2/表 3 的实体与谓词无法以 Go 常量书写 | 将 P0 列为唯一硬前置；如需先行演示，用项目内 `const` 表存放完整 IRI 并强制走 `sst.IRI(...)`，但禁止进入 P2（§10.2） | 本体负责人 | `go build ./...` 失败次数；`pim` 包元素数与附录 B 条数差异 |
| RK-02 | Dataset 标识不稳定 | 重命名已发布的业务图 IRI | `SyncFrom` 的 `WithDatasetIRIs` 历史指令失效（`iriToUUID` 以 IRI 推导 UUID），旧分发作业静默不传数据 | 命名空间注册表 + 变更评审：图 IRI 一经发布不改名，改名即新条目，旧条目走 `Deprecated`；每次图 IRI 变更必须同步修改分发作业清单并做回归 | RDL/平台管理员 | 图 IRI 变更登记数；同步后目标仓库 Dataset 列表与源仓库差异 |
| RK-03 | `AddStatement` 在三元组已存在时 panic（G-09） | 适配器重试/消息重放/幂等重入 | 适配器进程崩溃，入库链路中断 | 代码评审硬检查项：适配器与网关一律用 `AddStatementAlt`；写前 `GetObjects(pred)` 判重；单测必须包含"同报文连写三次"用例 | 适配器开发 | panic 恢复次数（`sst/errrecovery.go`）；重放测试通过率 |
| RK-04 | 把 SHACL 桩实现当门禁（G-02） | 误用 `validate.ValidateStage` 作为入库条件 | `sh:Conforms` 恒为 `false`，要么全部拒收、要么被当作"可忽略的报错"而整体放弃校验 | 明确约定：门禁只认 `validate.ValidateAll` + 规则引擎结果；`ValidateStage`/`ExtractShapes` 仅用于形状盘点，禁用于生产链路（代码注释处声明） | 校验服务负责人 | 入库拒绝原因分布（出现 `Conforms=false` 即为实现误用告警） |
| RK-05 | 索引重建窗口 | `DerivePackageVersion` 变更（G-08） | 全量重建期间检索结果不完整，跨系统查询瞬时不可用 | 版本变更与同步低峰同窗口安排；先在预发布仓库验证；对外的查询 API 在服务降级时回退到图遍历 | 平台运维 | 重建时长；重建窗口内的查询失败率 |
| RK-06 | RDL 词条膨胀与粒度过细 | 各部门自由申请词条，无维度约束 | 消歧失效（同一实例在同一维度上多条分类），比对与验收工作量上升 | `rdl/dim` 维度强制声明 + 互斥校验（§4.4）；粒度以提示级发现进 `exchange:validation-report`，季度清理；新词条申请必须回答"现有粗词条能否完成检索/比对/验收" | RDL 管理员 | Approved/RDI 总数环比；同维度多分类的发现数 |
| RK-07 | 组织间快照不可解析 | 发送方引用了本地私有 RDL，或 `rdlSnapshot` 指向未发布 commit | 接收方无法解释 RDI，语义交换失效 | 报文受理时先校 `exch:rdlSnapshot`/`exch:ontologySnapshot` 在本方受信镜像中存在（§5.2 步骤 2）；离线交付必须附 RDL 快照 TriG；不匹配直接拒收 | 网关开发 | 快照解析失败次数；受信 RDL 镜像同步滞后量 |
| RK-08 | 术语口径漂移 | 实施方自定义谓词/修改命名空间，与分册不一致 | 交付验收失败，跨组织互认不通 | 约定"冲突时以分册为准"（文档信息表下方 NOTE）；命名空间与谓词清单固定于 §3.3/§4.2/附录 B，修改需同时更新分册并走 PR | 标准符合性评审人 | 实现与分册的差异清单条数；互认比对不一致项 |
| RK-09 | 治理与容量失衡 | 报文与校验报告全量留档于 `exchange` | 仓库体积无限增长；配额超限时写入失败（`sst.ErrQuotaExceeded`） | `exchange` 走独立容量预警与保留策略（仅错误报文与审计相关报文长期保留）；定期以 `WriteSstFilesDirectory` 导出归档后清理（§7.5） | 平台运维 | `exchange` 仓库占用增长率；`ErrQuotaExceeded` 发生次数 |

> [!TIP]
> 上表的 RK-01/RK-03/RK-04/RK-05 全部源于"把分册用词直接当作核心库能力"的误读。评审时建议要求实施方出示 §2.2 九项缺口的逐条处置证据（代码位置或交付物名称），而非只确认方案文字已写明。

---

## 附录 A　关键 API 速查（与仓库当前代码一致）

> 以下签名均从 `sst/`、`tools/validate/` 现有代码拄录，可直接用于编码；与本节不一致的写法（无论来自旧文档还是外部资料）一律以代码为准。

### A.1 仓库与多仓库托管

```go
// 本地单仓库（LocalFull/LocalBasic 由 revisionHistory 等内部配置决定）
func sst.CreateLocalRepository(repoDir string, email string, name string, revisionHistory bool) (Repository, error)
func sst.OpenRemoteRepository(ctx context.Context, URL string, tlsOption grpc.DialOption) (Repository, error)

// 多仓库托管：注意两个构造函数返回的是未导出具体类型，必须用接口变量接收
func sst.NewLocalSuperRepository(rootDir string) (*localSuperRepository, error)      // → var sr sst.SuperRepository
func sst.OpenRemoteSuperRepository(ctx context.Context, URL string, tlsOption grpc.DialOption) (*remoteSuperRepository, error)

type SuperRepository interface {
    URL() string
    Get(ctx context.Context, name string) (Repository, error)
    Create(ctx context.Context, name string) (Repository, error)
    Delete(ctx context.Context, name string) error
    List(ctx context.Context) ([]string, error)
    // … RegisterIndexHandler / Close 等
}

// 服务端
type RepositoryServerConfig struct {
    RepoDir    string
    Issuer     string               // 空或 "test://issuer" 时关闭 PerRepoAuth
    ClientID   string
    ServerCert *tls.Certificate
    Verbose    bool
    DeriveInfo *SSTDeriveInfo
    PerRepoAuth bool               // 由 NewSuperServer 自动计算，不要手工覆盖
}
func sst.NewServer(c *RepositoryServerConfig) (*RepositoryServer, error)          // 不接 opts
func sst.NewSuperServer(c *RepositoryServerConfig, opts ...grpc.ServerOption) (*SuperRepositoryServer, error)
```

### A.2 工作区、图与三元组

```go
Repository.OpenStage(mode TriplexMode) Stage                       // 无 ctx、无 error
Repository.Dataset(ctx context.Context, iri IRI) (Dataset, error)
Repository.Datasets(ctx context.Context) ([]IRI, error)
Repository.ForDatasets(ctx context.Context, c func(ds Dataset) error) error
Repository.CommitDetails(ctx context.Context, hashes []Hash) ([]*CommitDetails, error)
Repository.CheckoutCommit(ctx context.Context, commitID Hash, mode TriplexMode) (Stage, error)
Repository.Info(ctx context.Context, branchName string) (RepositoryInfo, error)
Repository.Log(ctx context.Context, start, end *int) ([]RepositoryLogEntry, error)
Repository.ExtractSstFile(ctx context.Context, namedGraphRevision Hash, w io.Writer) error
Repository.DocumentSet(ctx context.Context, MIMEType string, source *bufio.Reader) (Hash, error)
Repository.SyncFrom(ctx context.Context, from Repository, options ...SyncOption) error

sst.OpenStage(mode TriplexMode) Stage                              // 临时（ephemeral）Stage
Stage.CreateNamedGraph(iri IRI) NamedGraph
Stage.NamedGraph(iri IRI) NamedGraph
Stage.ReferencedGraph(iri IRI) NamedGraph
Stage.ReferencedGraphs() []NamedGraph
Stage.Commit(ctx context.Context, message string, branchName string) (Hash, []uuid.UUID, error)
Stage.LinkToRepository(ctx context.Context, repo Repository, branch string) error  // branch=="" → ErrEmptyBranchName
Stage.MoveAndMerge(ctx context.Context, from Stage) (*MoveAndMergeReport, error)
Stage.AlignHistory(from Stage)                                      // 无 ctx、无返回值
Stage.WriteSstFilesDirectory(stageDir fs.FS) error
Stage.RdfWrite(w io.Writer, format RdfFormat) error                 // Turtle 只输出第一个图
Stage.Info() StageInfo

NamedGraph.CreateIRINode(fragment string, types ...Term) IBNode
NamedGraph.GetIRINodeByFragment(fragment string) IBNode
NamedGraph.AddImport(ng NamedGraph) error                           // 限同一 Stage 内的图
NamedGraph.LinkToRepository(ctx context.Context, repo Repository, branch string) error
NamedGraph.RdfWrite(w io.Writer, format RdfFormat) error

IBNode.AddStatement(predicate Node, object Term)                    // 已存在则 panic（G-09）
IBNode.AddStatementAlt(predicate Node, object Term) error          // 适配器应用此变体
IBNode.CheckTriple(predicate Node, object Term) bool
IBNode.GetObjects(predicate Node) []Term
IBNode.ForAll(c func(a int, subject IBNode, predicate IBNode, object Term) error) error
//   重要：ForAll 同时回调正向与逆向三元组（本节点为宾语时，s/p 为三元组主语与谓语，o 为本节点），
//   因此"哪些活动作用于本资产"这类反查可在节点上直接完成，无需自建反向索引。
NamedGraph.ForIRINodes(c ForEachNode) error        // type ForEachNode func(d IBNode) error
NamedGraph.ForAllIBNodes(c ForEachNode) error
IBNode.TypeOf() IBNode
IBNode.Is(e Elementer) bool
IBNode.IsKind(e ElementInformer) bool
IBNode.InVocabulary() ElementInformer
IBNode.OwningGraph() NamedGraph
```

### A.3 读写与字面值

```go
func sst.RdfRead(reader *bufio.Reader, f RdfFormat, readErrorHandler readErrorHandler, Mode TriplexMode) (Stage, error)
// 格式仅两种对外可用：RdfFormatTurtle、RdfFormatTriG
// 错误处理：sst.StrictHandler（语法错误即终止）/ sst.RecoverHandler

// 字面值均为 sst 包内的定义类型（sst/literals.go），写法是类型转换而非函数调用：
type sst.String string / Integer int64 / Int int32 / Long int64 / Double float64 / Boolean bool
type sst.Byte int8 / Short int16 / UnsignedLong uint64 / Float float32

sst.IRI("http://…#fragment")                              // type IRI string（vocabulary.go）
sst.String("SN-UNIT-202611001")                         // xsd:string
sst.Integer(25) / sst.Double(0.35) / sst.Boolean(true)
sst.LangStringOf(val, langTag string) LangString          // "空压机"@zh（唯一的构造函数之一）
sst.TypedStringOf(val string, t Node) TypedString         // 日期时间靠此表达：
//   sst.TypedStringOf("2026-11-19T09:12:03+08:00", xsd.DateTime)

func sst.NamespaceToPrefix(iri string) (prefix string, found bool)  // 需先导入 vocabularies/dict
```

### A.4 校验与数据集分支

```go
func validate.Validate(stage sst.Stage, kinds ...validate.ValidationKind) (*validate.ValidateReport, error)
func validate.ValidateAll(validationStage sst.Stage, referenceStages ...sst.Stage) (*validate.ValidateReport, error)
// kinds：validate.KindRdfType / KindDomainRange / KindFunctionalProperty
// ValidateReport 字段：Kinds、Passed、Findings、Generated；输出用 FormatHumanReadable()

func validate.ExtractShapes(stShapes sst.Stage) *shapesStruct   // 返回未导出类型，只能用 := 接；仅盘点，不作门禁
func validate.ValidateStage(st sst.Stage) sst.NamedGraph        // 桩：Conforms 恒 false，禁用于生产（G-02）

Dataset.Branches(ctx context.Context) (map[string]Hash, error)
Dataset.LeafCommits(ctx context.Context) ([]Hash, error)
Dataset.CommitDetailsByBranch(ctx context.Context, branch string) (*CommitDetails, error)
Dataset.SetBranchCommit(ctx context.Context, commit Hash, branch string) error
Dataset.RemoveBranch(ctx context.Context, branch string) error
Dataset.CheckoutBranch(ctx context.Context, branchName string, mode TriplexMode) (Stage, error)
Dataset.CheckoutCommit(ctx context.Context, commitID Hash, mode TriplexMode) (Stage, error)
Dataset.CheckoutRevision(ctx context.Context, datasetRevision Hash, mode TriplexMode) (Stage, error)

sst.WithBranch(branchName string) SyncOption
sst.WithDatasetIRIs(datasetIRIs ...IRI) SyncOption
sst.DefaultBranch                                         // "master"（sst/commit.go）
sst.HashNil() / Hash.IsNil() / sst.StringToHash(str)
```

### A.5 认证

```go
sstauth.AccessMode_None / ReadOnly / ReadWrite / Admin
sstauth.ContextWithAuthProvider(ctx context.Context, p Provider) context.Context
sstauth.PerRepoClientID(superClientID, repoName string) string   // → "<clientID>#<repoName>"
```

---

## 附录 B　`pim.ttl` 参考源（处置 G-01）
> 定位：仅补齐 sst-core 现有词汇包缺少的 15926-2 实体与谓词；类一律以 `lci:*` 为父类，不自建新概念层（R-01）。
> 使用：存于 `sst-ontologies` 的 `pim/pim.ttl`，执行 `go run ./tools/compiler` 后生成 `vocabularies/pim`。

```turtle
@prefix pim:   <http://reference.sst-lci.net/pim#> .
@prefix lci:   <http://ontology.semanticstep.net/lci#> .
@prefix owl:   <http://www.w3.org/2002/07/owl#> .
@prefix rdf:   <http://www.w3.org/1999/02/22-rdf-syntax-ns#> .
@prefix rdfs:  <http://www.w3.org/2000/01/rdf-schema#> .
@prefix skos:  <http://www.w3.org/2004/02/skos/core#> .
@prefix xsd:   <http://www.w3.org/2001/XMLSchema#> .

<http://reference.sst-lci.net/pim> a owl:Ontology ;
    rdfs:label "SST-LCI 15926-2 补齐实体与谓词（pim）"@zh ,
               "ISO 15926-2 missing entities and predicates for SST-LCI"@en ;
    owl:versionInfo "1.0" ;
    skos:note "仅补齐 vocabularies/lci 未提供的元模型实体与谓词；不得在此新增业务概念。"@zh .

### ---------- 类 ----------

pim:ClassifiedReferenceData a owl:Class ;
    rdfs:label "已分类参考数据（RDI）类型"@zh, "Classified Reference Data"@en ;
    skos:definition "RDI 自身的类型；RDI 是实例而不是类，不得用作 rdf:type（R-04）。"@zh .

pim:ReferenceDataState a owl:Class ;
    rdfs:label "参考数据状态"@zh ;
    skos:definition "RDI 生命周期状态类型，取值限于 Draft/Approved/Deprecated 三个个体。"@zh .

pim:Draft     a pim:ReferenceDataState ; rdfs:label "草案"@zh .
pim:Approved  a pim:ReferenceDataState ; rdfs:label "已发布"@zh .
pim:Deprecated a pim:ReferenceDataState ; rdfs:label "已废弃"@zh .

pim:PartyRole a owl:Class ;
    rdfs:subClassOf lci:ArrangedIndividual ;
    rdfs:label "参与方角色"@zh, "Party Role"@en ;
    skos:definition "参与方在具体关系中的身份；客户/供应商/承包商均落于此类，不作一级实体（R-02）。"@zh .

pim:Constraint a owl:Class ;
    rdfs:subClassOf lci:Individual ;
    rdfs:label "约束"@zh, "Constraint"@en ;
    skos:definition "对对象、属性或活动的限定条件（订单条款、工单要求、质保条件）。"@zh .

pim:IndirectProperty a owl:Class ;
    rdfs:subClassOf lci:Individual ;
    rdfs:label "间接属性"@zh, "Indirect Property"@en ;
    skos:definition "需经 relatesTo 指向宿主对象的属性，必带取值与计量单位。"@zh .

pim:ClassificationDimension a owl:Class ;
    rdfs:label "分类维度"@zh ;
    skos:definition "用于判定同一实例上多个分类是否互斥的分组依据。"@zh .

### ---------- 对象属性 ----------

pim:hasClassifiedReferenceData a owl:ObjectProperty ;
    rdfs:label "以 RDI 分类"@zh ;
    skos:definition "实例到 RDI 的语义消歧关系，语义交换的唯一消歧入口（R-03）。"@zh ;
    rdfs:range pim:ClassifiedReferenceData .

pim:isClassifiedAs a owl:ObjectProperty ;
    rdfs:label "可作为…的分类"@zh ;
    skos:definition "RDL 治理侧声明本词条可分类哪些概念层类（R-05 比较基准）。"@zh ;
    rdfs:domain pim:ClassifiedReferenceData .

pim:hasRole a owl:ObjectProperty ;
    rdfs:domain lci:Individual ;
    rdfs:range  pim:PartyRole ;
    rdfs:label "具有角色"@zh ;
    skos:definition "域限于 lci:Individual，使实物、活动与约束（如订单）均可挂载角色。"@zh .

pim:hasConstraint a owl:ObjectProperty ;
    rdfs:domain lci:Individual ;
    rdfs:range  pim:Constraint ;
    rdfs:label "具有约束"@zh .

pim:affects a owl:ObjectProperty ;
    rdfs:domain lci:Activity ;
    rdfs:range  lci:PhysicalObject ;
    rdfs:label "作用于"@zh ;
    skos:definition "制造/维护活动与资产实例的连接，使履历可回溯。"@zh .

pim:relatesTo a owl:ObjectProperty ;
    rdfs:domain pim:IndirectProperty ;
    rdfs:range  lci:Individual ;
    rdfs:label "关联至"@zh .

pim:hasUnitOfMeasure a owl:ObjectProperty ;
    rdfs:domain lci:Individual ;
    rdfs:range  lci:Individual ;
    rdfs:label "计量单位"@zh ;
    skos:definition "值域限于 rdl/unit 词条或 qau:* 概念，禁止自由文本。"@zh .

pim:hasBusinessState a owl:ObjectProperty ;
    rdfs:range pim:ClassifiedReferenceData ;
    rdfs:label "业务状态"@zh .

pim:hasDocument a owl:ObjectProperty ;
    rdfs:range lci:Individual ;
    rdfs:label "关联文档"@zh .

pim:hasReferenceDataStatus a owl:ObjectProperty ;
    rdfs:domain pim:ClassifiedReferenceData ;
    rdfs:range  pim:ReferenceDataState ;
    rdfs:label "词条状态"@zh .

pim:replaces a owl:ObjectProperty ;
    rdfs:domain pim:ClassifiedReferenceData ;
    rdfs:range  pim:ClassifiedReferenceData ;
    rdfs:label "替代"@zh .

pim:hasClassificationDimension a owl:ObjectProperty ;
    rdfs:domain pim:ClassifiedReferenceData ;
    rdfs:range  pim:ClassificationDimension ;
    rdfs:label "所属分类维度"@zh .

### ---------- 数据属性 ----------

pim:identifiedBy a owl:DatatypeProperty ;
    rdfs:range xsd:string ;
    rdfs:label "外部系统标识"@zh ;
    skos:definition "只接受字面值，不得指向 IRI（R-07）；跨系统关联查询的主经路径。"@zh .

pim:hasValue a owl:DatatypeProperty ;
    rdfs:label "取值"@zh ;
    skos:definition "不声明 domain：主要宿主是 pim:IndirectProperty，但约束条款（如交付日期）同样携带取值；必填性由模板与规则引擎保证，不靠 domain 推理。"@zh .

pim:hasRecordedTime a owl:DatatypeProperty ;
    rdfs:range xsd:dateTime ;
    rdfs:label "记录生成时间"@zh ;
    skos:definition "与源系统业务时间区分，用于审计与乱序处理（R-08）。"@zh .

pim:hasStartDate a owl:DatatypeProperty ;
    rdfs:domain lci:Activity ; rdfs:range xsd:dateTime ; rdfs:label "活动开始"@zh .

pim:hasEndDate a owl:DatatypeProperty ;
    rdfs:domain lci:Activity ; rdfs:range xsd:dateTime ; rdfs:label "活动结束"@zh .

pim:hasLocation a owl:DatatypeProperty ;
    rdfs:range xsd:string ;
    rdfs:label "原文地址"@zh ;
    skos:definition "只存引用地址，不内嵌术语定义或文档正文（R-06）。"@zh .

pim:hasDescription a owl:DatatypeProperty ;
    rdfs:range xsd:string ;
    rdfs:label "说明"@zh .
```

> [!WARNING]
> P0 自检口径：本参考源应产出 **6 个 owl:Class + 3 个状态个体 + 19 条谓词（12 对象属性 / 7 数据属性）**。编译后请核对 `go run ./tools/compiler` 日志中这三组数量，并确认 `vocabularies/pim` 的 `ElementInfo` 中每条谓词的 `ADomain/ARange` 非空（空值意味着术语拼写漂出命名空间，会使 §6.4 的 R-01/R-05 判定静默失效）。本附录与 §4.2 元素清单为唯一基线，后续新增谓词必须同步更新两处。

---

## 附录 C　完整语义包 TriG 示例
> 覆盖分册 §5.1（资产分类）、§5.2（制造活动）、§5.3（订单约束）、§5.4（出厂试验间接属性）四个片段。
> 按 §5.1 的单目标约束拆为两个包：**示例 A** 写入 `mes` 仓库（三张业务图），**示例 B** 写入 `crm` 仓库（一张业务图）。
> 自检：仅 RDI IRI 出现在宾语位（R-06）；每个实例 ≥ 1 条分类（R-03）；`identifiedBy` 为字面值（R-07）；活动带 `affects` 与起止时间且全部实例带 `hasRecordedTime`（R-08）；同一维度上分类至多一条（§4.4）。

### C.1 示例 A：MES 履历包（`exch:targetRepository "mes"`）

```trig
@prefix exch:    <http://reference.sst-lci.net/exchange#> .
@prefix pim:     <http://reference.sst-lci.net/pim#> .
@prefix lci:     <http://ontology.semanticstep.net/lci#> .
@prefix tpl:     <http://reference.sst-lci.net/tpl#> .
@prefix xsd:     <http://www.w3.org/2001/XMLSchema#> .

# RDI：节点命名空间 = RDL 图 IRI + "#"（§3.3 约定 1）
@prefix refeq:    <http://reference.sst-lci.net/rdl/equipment#> .
@prefix refact:   <http://reference.sst-lci.net/rdl/activity#> .
@prefix refrole:  <http://reference.sst-lci.net/rdl/role#> .
@prefix refprop:  <http://reference.sst-lci.net/rdl/property#> .
@prefix refunit:  <http://reference.sst-lci.net/rdl/unit#> .
@prefix refstate: <http://reference.sst-lci.net/rdl/state#> .

# 业务实例：节点命名空间 = 业务图 IRI + "#"（与 CreateIRINode 的展开规则一致）
@prefix mesb:  <http://data.acme.net/mes/serial-batch#> .
@prefix mesa:  <http://data.acme.net/mes/activity#> .
@prefix mest:  <http://data.acme.net/mes/test-result#> .
@prefix crmc:  <http://data.acme.net/crm/contract-constraint#> .

# ---------- ① 报文头（图 IRI 用 / 分隔，避开与节点 # 命名空间冲突） ----------
<http://reference.sst-lci.net/exchange/header> {
  exch:payload_PKG-20261119-000187 a exch:PayloadHeader ;
      exch:payloadID        "PKG-20261119-000187" ;
      exch:sourceSystem     "MES-LINE-02" ;
      exch:targetRepository "mes" ;
      exch:templates        tpl:Tpl_AssemblyRecord_V3, tpl:Tpl_TestRecord_V2 ;
      exch:rdlSnapshot      "b58:4Yt3KpZx…" ;
      exch:ontologySnapshot "b58:9mQvZ2rL…" ;
      exch:createdAt        "2026-11-19T09:12:03+08:00"^^xsd:dateTime .
}

# ---------- ② 资产实例与分类（对应分册 §5.1；图 IRI 即 Dataset mes/serial-batch） ----------
<http://data.acme.net/mes/serial-batch> {
  mesb:unit_0001 a lci:ArrangedIndividual ;
      pim:identifiedBy                   "SN-UNIT-202611001" ;
      pim:hasClassifiedReferenceData     refeq:ref_equipment_air_compressor ;
      pim:hasBusinessState               refstate:Status_InService ;
      pim:hasRecordedTime                "2026-11-19T09:12:01+08:00"^^xsd:dateTime .

  # 另一维度（样机），不违反互斥；写同一主语，入库后与上方三元组合并为同一节点
  mesb:unit_0001 pim:hasClassifiedReferenceData refeq:ref_equipment_air_compressor_expl .

  # 约束绑定点：由 MES 侧书写（分册 §7.1 职责边界），宾语是 crm 仓库中的节点 IRI
  mesb:unit_0001 pim:hasConstraint crmc:ctr_ORD-20261012-003 .
}

# ---------- ③ 制造活动与操作者角色（对应分册 §5.2；图 IRI 即 Dataset mes/activity） ----------
<http://data.acme.net/mes/activity> {
  mesa:act_asm_7791 a lci:Activity ;
      pim:hasClassifiedReferenceData     refact:ref_activity_final_assembly ;
      pim:affects                        mesb:unit_0001 ;
      pim:hasStartDate                   "2026-11-18T20:05:00+08:00"^^xsd:dateTime ;
      pim:hasEndDate                     "2026-11-18T21:40:00+08:00"^^xsd:dateTime ;
      pim:hasRecordedTime                "2026-11-19T09:12:02+08:00"^^xsd:dateTime ;
      pim:hasRole                        mesa:role_operator_118 .

  mesa:role_operator_118 a pim:PartyRole ;
      pim:identifiedBy                   "EMP-118" ;
      pim:hasClassifiedReferenceData     refrole:Role_Operator ;
      pim:hasRecordedTime                "2026-11-19T09:12:02+08:00"^^xsd:dateTime .
}

# ---------- ④ 出厂试验间接属性（对应分册 §5.4；图 IRI 即 Dataset mes/test-result） ----------
<http://data.acme.net/mes/test-result> {
  mest:ip_flow_0001 a pim:IndirectProperty ;
      pim:relatesTo                      mesb:unit_0001 ;
      pim:hasClassifiedReferenceData     refprop:Prop_AirFlow ;
      pim:hasValue                       12.6 ;
      pim:hasUnitOfMeasure               refunit:Unit_m3_per_min ;
      pim:hasRecordedTime                "2026-11-19T09:12:03+08:00"^^xsd:dateTime .

  mest:ip_press_0001 a pim:IndirectProperty ;
      pim:relatesTo                      mesb:unit_0001 ;
      pim:hasClassifiedReferenceData     refprop:Prop_DischargePressure ;
      pim:hasValue                       0.85 ;
      pim:hasUnitOfMeasure               refunit:Unit_MPa ;
      pim:hasRecordedTime                "2026-11-19T09:12:03+08:00"^^xsd:dateTime .
}
```

### C.2 示例 B：CRM 履约约束包（`exch:targetRepository "crm"`，对应分册 §5.3）

```trig
@prefix exch:    <http://reference.sst-lci.net/exchange#> .
@prefix pim:     <http://reference.sst-lci.net/pim#> .
@prefix tpl:     <http://reference.sst-lci.net/tpl#> .
@prefix qau:     <http://ontology.semanticstep.net/qau#> .
@prefix xsd:     <http://www.w3.org/2001/XMLSchema#> .

@prefix refcon:   <http://reference.sst-lci.net/rdl/constraint#> .
@prefix refrole:  <http://reference.sst-lci.net/rdl/role#> .
@prefix refprop:  <http://reference.sst-lci.net/rdl/property#> .
@prefix crmc:     <http://data.acme.net/crm/contract-constraint#> .

<http://reference.sst-lci.net/exchange/header> {
  exch:payload_PKG-20261119-000188 a exch:PayloadHeader ;
      exch:payloadID        "PKG-20261119-000188" ;
      exch:sourceSystem     "CRM-PROD" ;
      exch:targetRepository "crm" ;
      exch:templates        tpl:Tpl_ContractConstraint_V2 ;
      exch:rdlSnapshot      "b58:4Yt3KpZx…" ;
      exch:ontologySnapshot "b58:9mQvZ2rL…" ;
      exch:createdAt        "2026-11-19T09:20:41+08:00"^^xsd:dateTime .
}

# 图 IRI 即 Dataset crm/contract-constraint
<http://data.acme.net/crm/contract-constraint> {
  crmc:ctr_ORD-20261012-003 a pim:Constraint ;
      pim:identifiedBy                   "ORD-20261012-003" ;
      pim:hasClassifiedReferenceData     refcon:Con_OrderWarranty ;
      pim:hasConstraint                  crmc:ctr_deliv_01 ;
      pim:hasRole                        crmc:role_customer_9031 ;
      pim:hasRecordedTime                "2026-11-19T09:20:40+08:00"^^xsd:dateTime .

  crmc:ctr_deliv_01 a pim:Constraint ;
      pim:identifiedBy                   "DLV-20261012-003-01" ;
      pim:hasClassifiedReferenceData     refcon:Con_DeliveryDate ;
      pim:hasValue                       "2026-12-31"^^xsd:date ;
      pim:hasRecordedTime                "2026-11-19T09:20:40+08:00"^^xsd:dateTime .

  crmc:role_customer_9031 a pim:PartyRole ;
      pim:identifiedBy                   "CUST-9031" ;
      pim:hasClassifiedReferenceData     refrole:Role_Customer ;
      pim:hasRecordedTime                "2026-11-19T09:20:40+08:00"^^xsd:dateTime .

  # 质保区间：带单位与限值的间接属性，宿主为订单约束本身
  crmc:ip_warranty_003 a pim:IndirectProperty ;
      pim:relatesTo                      crmc:ctr_ORD-20261012-003 ;
      pim:hasClassifiedReferenceData     refprop:Prop_WarrantyPeriod ;
      pim:hasValue                       24 ;
      pim:hasUnitOfMeasure               qau:Month ;
      pim:hasRecordedTime                "2026-11-19T09:20:40+08:00"^^xsd:dateTime .
}
```

> [!IMPORTANT]
> 两个包演示了四条易错点，评审时请逐条比对：
> 1. **图 IRI 与节点 IRI 不是同一命名空间**。图写成 `<http://data.acme.net/mes/serial-batch>`，节点写成 `mesb:unit_0001`（展开为 `…/serial-batch#unit_0001`）。两者必须按§3.3 约定 1 对齐，否则 `CreateIRINode`/`GetIRINodeByFragment` 生成的 IRI 与报文里的 IRI 不是同一个节点，入库后会得到两个重复资产。
> 2. **跨仓库引用只传 IRI**。示例 A 中 `mesb:unit_0001 pim:hasConstraint crmc:ctr_ORD-20261012-003` 的宾语属于 `crm` 仓库，入库后该节点所属图进入 `Stage.ReferencedGraphs`，不复制正文（R-06）；反之示例 B 绝不写 `hasConstraint`，因为"哪个资产受哪条约束限定"是 MES 侧的技术事实。
> 3. **跨图引用必须用目标图的完整前缀**。示例 A 的 activity 图与 test-result 图都以 `mesb:unit_0001` 为宾语，不能写成 `unit_0001` 或本图前缀，因为 fragment 只在 owning 图内有效（§3.3 约定 2）。
> 4. **单位可用内建 `qau:*` 个体**。示例 B 的 `pim:hasUnitOfMeasure qau:Month` 直接指向内建词汇包（`vocabularies/qau`），避免重复维护 ISO 80000（§4.2 取舍表）；若该单位不在 qau 中，才改用 `refunit:` 词条。

受理后，接收方只需 `sst.RdfRead(..., sst.RdfFormatTriG, sst.StrictHandler, sst.DefaultTriplexMode)` 即可得到示例 A 的四张图与示例 B 的两张图；报文中无任何术语定义正文，解释能力全部依赖 `exch:rdlSnapshot` 指向的 RDL 镜像。

> [!NOTE]
> 示例中故意只有 `PartyRole` 而无 `Organization` 节点：参与方主体（客户企业）留在 CRM 源系统，语义包仅传"角色 + 外部标识"，双方靠 `pim:identifiedBy "CUST-9031"` 对齐。原因有二：一是多一个一级实体就多一项分类与状态必填（R-03/R-08），会在语义层里"影子重建"客户主数据，违反分册 §4.2 的职责边界；二是组织实体的变更频率远高于角色，同步它只会抬高基线扰动。若确实需要跨包引用参与方，用 `pim:hasDocument` + `pim:hasLocation "crm://party/CUST-9031"` 指向源系统即可。

---

## 附录 D　与既有《CRM_MES_数据交换技术方案_sst_core》的差异

旧文档存在若干与仓库代码不符的 API 写法，本文不沿用；若两份文档同时存在，以本文与代码为准。

| 项 | 旧文档写法 | 仓库事实 | 本文处理 |
|---|---|---|---|
| 服务端配置 | `sst.SuperRepositoryServerConfig` | 无此类型 | 统一用 `sst.RepositoryServerConfig`（§8.1） |
| 服务端构造 | `sst.NewSuperRepositoryServer(...)` | 无此函数 | `sst.NewSuperServer(c *RepositoryServerConfig, opts ...grpc.ServerOption)` |
| 入库门禁 | "通过 `Pre-Commit` 条件注册拦截器" | `repoConfig.preCommitCondition` 为内部字段，无公开注册 API | 门禁下沉到网关：先校验后 `Commit`（§6.1） |
| 序列化 | "RDF/XML 批量包 + JSON-LD 推送由核心库输出" | `RdfFormat` 仅 `RdfFormatTurtle`/`RdfFormatTriG` | TriG 为主，JSON-LD/RDF/XML 由网关转换器产出（§5.6） |
| 谓词书写 | 直接使用 `identifiedBy`/`hasClassifiedReferenceData` 等常量 | `vocabularies/*` 中不存在这些术语（G-01） | 先落 `pim.ttl` 并编译，未编译前不得进入 P2（§10.1） |

## 附录 E　术语与代码入口速查

| 术语 | 本文含义 | 代码/文档入口 |
|---|---|---|
| RDI | 已分类的参考数据条目（实例，非类） | `NamedGraph.GetIRINodeByFragment`；`pim:ClassifiedReferenceData` |
| RDL | 受控 RDI 的集合与治理体 | 仓库 `sst-ref-rdl`，每模块一个 NamedGraph |
| 语义包 | 一次交换的最小自描述单元 | 一个 TriG 文件 / 一个 Stage |
| 基线 | 一组数据集的版本快照 | `master` 分支 commit hash；`Dataset.Branches` |
| 快照标识 | 报文可解释性的前提 | `exch:rdlSnapshot` / `exch:ontologySnapshot` |
| 受信镜像 | 本方可解析发送方 RDI 的只读副本 | `Repository.SyncFrom` 或 `.sst` 文件分发 |
| 错误级发现 | 阻断入库 | 网关 `ErrSemanticInvalid`（§5.2） |
| 警告/提示级 | 入库但需复核 | `exchange/validation-report`（§6.5） |
| 词汇包 | 编译期常量与 domain/range 来源 | `tools/compiler` → `vocabularies/*` |
| 派生索引 | RDF 到 Bleve 文档的映射 | `defaultderive.DeriveInfo()`；`sst.SSTDeriveInfo` |
| 原文留档 | 文档证据而非术语正文 | `Repository.DocumentSet/Document` |
| 运维入口 | 值守与 AI 会话 | `cli/CLI_INTRODUCTION.md`；`mcp/cmd/server.go` |

---

> 本文完。评审重点：§1.3 符合性声明、§2.2 缺口处置、§10.1 Gate 与 §11 风险。上述三处任一未达成，方案不能进入实施。

---
