# 空白新局

本目录的第 0 回合、空账本和 TODO 仅是初始化结构，不包含已有游玩记录。默认 `initializationStatus=pending`，不能推进。

## 初始化清单

1. 填写 `当前状态.json` 的主角姓名、性别、年龄、公开能力、初始地点、阶段、时间线和下一入口；删除不适用的字段或明确为空，不保留 TODO。初始 `currentRound=0`、`nextRound=1`。
2. 根据玩家选择填写 `角色设定/玩家角色卡.md`、`私有记忆/玩家个人.md`、`导演层/世界隐藏设定.md`、`序章/开局规划.md`。初始关系、秘密和长期授权须由玩家确认。
3. 在 `Agent配置.json` 登记实际常驻势力，类型为 `faction`，填写 UID 与私有文件名；不要注册代演玩家角色的 `protagonist` Agent。参考 `Agent配置示例.json`，示例条目不会自动加载。
4. 每个势力建立对应的 `私有记忆/<privateFiles中的名称>.md`；初始事实明确写出知情节点与来源。联合组织拆开全档和协同账本；低层视图用 `promptPrivateFiles` 与 `promptKnowledgeLevels` 限制。
5. 需要年龄映射时填写 `交互/时间轴锚点.json`，不要复制旧局时间轴。需要独立临时角色时登记 `characterIds` 与 `open / paused / closed` 状态；没有则保持空数组。
6. 玩家确认后把 `initializationStatus` 改为 `ready`，运行包内恢复摘要生成、根目录重建和一致性检查。所有检查通过后报告基线并等待玩家行动。

本目录缺少世界书和引擎时，请从提交包根目录运行初始化脚本组合完整周目。日常恢复先读 `AGENTS.md`；动态状态只读 `当前状态.json`。本局生成的记录保持私人。
