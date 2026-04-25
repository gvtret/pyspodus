# Аналитический отчёт по реализации ПО для сбора данных с ПУЭ по СПОДЭС и выдачи данных по СПОДУС

## Executive summary

На основании предоставленных стандартов entity["organization","ПАО «Россети»","power grid company"] наиболее практичным и наименее рискованным вариантом для первой промышленной версии выглядит **модульный монолит на Java со Spring Boot, Hibernate и PostgreSQL**, в котором южное направление реализует **DLMS/COSEM-клиент по СПОДЭС** для работы с ПУ через **HDLC** и **WRAPPER**, а северное направление — **DLMS/COSEM-сервер по СПОДУС** для выдачи данных верхнему уровню по запросу. Такой вариант лучше всего бьётся с реальными требованиями стандартов: СПОДЭС описывает модель ПУ, типы соединений, транспортные профили HDLC/TCP/UDP, требования к портам и режимам обмена; СПОДУС описывает модель ИВКЭ, работу прямого канала доступа, типы соединений с ИВК, инициативные сообщения и обязательные объекты/журналы на стороне УСПД/ИВКЭ. Типовые требования к ПО ИВК, общие требования к УСД и программа испытаний дополняют картину с точки зрения функций, хранения данных, испытаний и эксплуатационной готовности. fileciteturn0file1 fileciteturn0file2 fileciteturn0file3 fileciteturn0file4 fileciteturn0file0

Ключевая проектная идея: **не писать DLMS/HDLC/WRAPPER-стек с нуля**, а использовать готовую Java-библиотеку как низкоуровневую основу для DLMS/COSEM и транспорта, а поверх неё реализовать профильную логику СПОДЭС/СПОДУС, маппинг OBIS/COSEM, политику доступа, хранение сырых и нормализованных данных, а также серверную модель ИВКЭ. Для Java-проекта самым практичным кандидатом является Gurux.DLMS: в официальной документации продукт позиционируется как библиотека для чтения DLMS/COSEM-совместимых счётчиков, доступная в том числе для Java; в примерах и обсуждениях прямо фигурируют выбор интерфейсного типа HDLC/WRAPPER и работа с логическими именами. Для последовательных портов на стороне RS-485 разумно брать jSerialComm, потому что он даёт кроссплатформенный доступ к COM/TTY без внешних библиотек и поддерживает одновременную работу с несколькими портами. citeturn3search0turn3search1turn3search3turn3search2turn3search12

При текущей степени определённости проект **не готов к точной смете фиксированной стоимости**: у вас есть хорошие нормативные документы, но отсутствуют несколько критичных проектных входов. Наиболее важные из них — точный baseline по версиям и приложениям СПОДЭС/СПОДУС, матрица моделей ПУ и их отклонений от стандарта, адресные схемы HDLC/WRAPPER, выбранные security suites и политика управления ключами, SLA по глубине хранения и времени ответа, а также тестовая матрица совместимости. Поэтому корректно планировать не точку, а диапазон: для команды порядка 4–5 человек и для первой версии с 3–5 моделями ПУ реалистичный диапазон — **примерно 155–235 человеко-дней**, либо **16–22 календарные недели**, если стенд ПУ и доступ к ключам/каналам предоставлены без задержек. Это инженерная оценка, а не норматив. Основание по областям требований и объёму проверки — стандарты на ПО ИВК, УСД и испытания. fileciteturn0file0 fileciteturn0file3 fileciteturn0file4

## Нормативная база и недостающие спецификации

В предоставленном наборе ключевыми для данного проекта являются пять документов. СТО 34.01-5.1-006-2023 задаёт **СПОДЭС версии 4** для ПУ на базе DLMS/COSEM, описывает общую схему взаимодействия с ПУ, обязательные логические устройства и объекты, типы соединений, прикладные функции, канальный и сетевой уровни, вопросы ИБ и примеры обмена. В частности, СПОДЭС использует сокращённую трёхуровневую модель OSI, предполагает трёхстадийный обмен, требует поддержку HDLC на P1/P2, допускает TCP/UDP-профили для IP-интерфейсов и требует, чтобы ПУ поддерживал не менее двух одновременных соединений; также стандарт выделяет типы соединений «Публичный клиент», «Считывание показаний», «Конфигуратор» и «Инициативный». fileciteturn0file1

СТО 34.01-5.1-013-2023 задаёт **СПОДУС** для ИВКЭ: описывает роль УСПД/ИВКЭ как сервера для ИВК и клиента по отношению к конечным ПУ, подключение к серверной части ИВКЭ, прямой канал доступа к ПУ, типы соединений с ИВК, инициативные сообщения, модель ИБ и информационную модель ИВКЭ. Важные для архитектуры детали: подключение к серверной части ИВКЭ по TCP должно использовать порт **4059**, а прямой канал доступа при TCP — порт **4065**; прямой канал использует HDLC-кадры и диапазон логических адресов **200–16381**; серверная часть ИВКЭ должна поддерживать четыре типа соединений с идентификаторами клиента **16 / 32 / 48 / 34**; для инициативных сообщений используется **DataNotification** по TCP или UDP и объект **PUSH setup**, а в модели ИВКЭ предусмотрены отдельные объекты для конфигурируемого списка приборов, таблицы прямого доступа, каналов, обнаруженных ПУ, политик доступа, заданий обмена, статусов и журналов. fileciteturn0file2

СТО 34.01-5.1-014-2025 задаёт общие технические требования к УСД. Для программной части важны требования к хранению и функциям УСД: хранение суточных данных о часовых приращениях минимум **90 суток** не менее чем с **750 ПУ**, хранение суточных данных о 30-минутных приращениях минимум **45 суток** не менее чем с **750 ПУ** для ОРЭМ, хранение месячных профилей энергопотребления минимум **36 месяцев**, а журналов событий, считанных с ПУ, — **3,5 года**; кроме того, для УСПД на ОРЭМ требуется автоматическая проверка времени в ПУ и коррекция при расхождении не реже чем раз в **30 минут**. Документ также требует интерфейс для передачи данных на уровень ИВК и позволяет использовать GSM/GPRS, RS-485/RS-232 или Ethernet. fileciteturn0file3

СТО 34.01-5.1-001-2025 задаёт типовые функциональные требования к ПО ИВК. Из того, что напрямую влияет на границы проекта: ПО должно обеспечивать сценарии сбора данных с ПУ и ИВКЭ, подключение по сквозному каналу к конечному ПУ при наличии такой функции, работу с показателями качества электроэнергии при наличии соответствующего функционала, а также базовые функции ИВК как системы хранения, обработки и представления результатов учёта. fileciteturn0file0

СТО 34.01-5.1-015-2025 задаёт типовую программу и методику испытаний АСУЭ: перечень документации, представляемой на испытания, объём испытаний, условия, порядок и методики. Среди типовых проверок — ревизия документации, маркировки и монтажа, проверка работоспособности по функциональному назначению, а для соответствующих контуров — защита информации. В перечне документов на испытания присутствуют, в частности, описание комплекса технических средств, описание постановок задач, описание информационного обеспечения, описание программного обеспечения, описание массива информации и проектная оценка надёжности. fileciteturn0file4

Ниже — перечень того, что для проекта остаётся **неуточнено** и должно быть получено до фиксации ТЗ и базового графика:

| Позиция | Статус | Зачем нужна |
|---|---|---|
| Точный project baseline по СПОДЭС/СПОДУС | **неуточнено** | Нужно утвердить, какие именно версии и приложения стандартов принимаются как обязательные для разработки и испытаний |
| Матрица моделей ПУ | **неуточнено** | Нужны поддерживаемые производители/модели, категории ПУ, обязательные/опциональные OBIS, отличия от чистого стандарта |
| Параметры HDLC | **неуточнено** | Адреса клиента/сервера, длина адресов, таймауты, размер окна, режимы Mode E/прямой HDLC, параметры RS-485 |
| Параметры WRAPPER | **неуточнено** | TCP/UDP-режим, host/port, keepalive, retry policy, MTU/fragmentation expectations, reconnect rules |
| Схема адресации ИВКЭ | **неуточнено** | Нужны правила назначения `direct_id`, соответствия `meter_id`, `channel_id`, реальных адресов ПУ и виртуальных адресов ИВКЭ |
| Требования безопасности | **неуточнено** | Security suite, GMAC/пароли/ключи, ротация ключей, KMS/HSM, журнал НСД, требования к криптопровайдерам и ключевому церемониалу |
| SLA и NFR | **неуточнено** | Объём ПУ, частота опроса, допустимые окна сбора, время ответа верхнему уровню, RPO/RTO, глубина retention raw/parsed |
| Эксплуатационный контур | **неуточнено** | On-prem/VM/K8s, ОС, JVM, требования к HA, резервированию, архиву, каналам связи и сегментации сети |
| Тестовый стенд | **неуточнено** | Нужны реальные ПУ/эмуляторы, доступ к сертификационной утилите из приложения Ж СПОДЭС и матрица совместимости |
| Приёмочные критерии с заказчиком | **неуточнено** | Нужен согласованный сценарный набор: штатный сбор, сбои связи, восстановление, безопасность, СПОДУС-запросы, pilot cutover |

Эти недостающие входы не блокируют старт архитектуры и каркаса, но напрямую влияют на длительность фаз протокольной интеграции, на объём тестов совместимости и на итоговую смету.

## Требования и выбранный стек

Ниже — синтез функциональных и нефункциональных требований из СТО по СПОДЭС, СПОДУС, ПО ИВК, УСД и программы испытаний, дополненный минимально необходимыми инженерными допущениями для боевой реализации. fileciteturn0file0 fileciteturn0file1 fileciteturn0file2 fileciteturn0file3 fileciteturn0file4

| Требование | Класс | Приоритет | Комментарий |
|---|---|---:|---|
| Сбор данных с ПУ по СПОДЭС через HDLC/WRAPPER | Функциональное | Must | Южный стек должен поддержать serial HDLC и IP WRAPPER/TCP/UDP |
| Работа с типами соединений СПОДЭС | Функциональное | Must | Публичный клиент / считыватель / конфигуратор / инициативный сценарий |
| Сценарии периодического и адресного чтения | Функциональное | Must | Плановые опросы + точечный запрос + чтение блоками + selective access |
| Хранение сырых и нормализованных данных | Функциональное | Must | Нужно для трассировки, расследований, повторного парсинга и аудита |
| Выдача данных верхнему уровню по СПОДУС | Функциональное | Must | Реализуется как северный DLMS/COSEM-server с объектной моделью ИВКЭ |
| Поддержка прямого канала доступа | Функциональное | Should | Особенно важна для конфигурирования и оперативного доступа |
| Инициативные сообщения | Функциональное | Should | Для событий УСПД/ПУ и реализации push-сценариев |
| Политики доступа, ключи, журнал НСД | Функциональное | Must | Без этого проект либо не пройдёт ИБ-приёмку, либо упрётся в эксплуатацию |
| Синхронизация и контроль времени ПУ | Функциональное | Must | Особенно для сценариев ОРЭМ |
| Журналы статусов, обменов и изменений объектов | Функциональное | Must | Это практически обязательный слой observability на уровне предметки |
| Масштабируемость до сотен и тысяч ПУ | НФТ | Must | Минимум — запас на 750 ПУ на узел хранения, лучше архитектурный headroom |
| Повторяемые релизы и миграции схемы | НФТ | Must | Без управляемых миграций БД проект быстро деградирует |
| Наблюдаемость и диагностика | НФТ | Must | Трейсы/метрики/health + сохранение raw exchange |
| Ошибкоустойчивость к сбоям канала | НФТ | Must | Retry, backoff, circuit breaking per channel/meter |
| Поддерживаемость и тестируемость | НФТ | Must | Контрактные/интеграционные/стендовые тесты через эмуляторы и реальные ПУ |
| Минимизация операционной сложности | НФТ | Must | Для первой версии это важнее “модной” микро-сервисности |

Коротко по вариантам реализации.

| Подход | Плюс | Минус | Риск |
|---|---|---|---|
| Собственный стек DLMS/HDLC/WRAPPER с нуля | Полный контроль и отсутствие vendor lock-in | Самый большой срок и объём низкоуровневой отладки | Высокий риск сорвать сроки на совместимости с реальными ПУ |
| Библиотека DLMS/COSEM + свой профиль СПОДЭС/СПОДУС | Самый быстрый путь к первому промышленному релизу | Нужно аккуратно обернуть библиотеку и изолировать её от предметной логики | Средний риск, но он управляем |
| ESB/SCADA-центричный слой с тонкой адаптацией | Быстро для very small scope | Плохо ложится на COSEM-объекты, selective access и СПОДУС-серверную модель | Высокий риск “костылей” на втором этапе |

**Выбор:** второй вариант — **модульный монолит + библиотечный протокольный слой**. Это самый простой инженерный путь: дешевле в сопровождении, проще отлаживается на стенде, легче проходит через приёмку и лучше совпадает с тем, как подобные системы исторически живут в эксплуатации.

Рекомендуемый стек:

| Слой | Рекомендуемый выбор | Обоснование |
|---|---|---|
| Платформа | Java 17+ | Консервативная база для современного Spring-стека; при желании внутри организации можно зафиксировать текущую LTS |
| Каркас приложения | Spring Boot | Даёт зрелую базу для конфигурации, DI, веб-слоя, scheduling и production-ready функций; Actuator предоставляет health/metrics/JMX/HTTP endpoints. citeturn0search0turn0search16 |
| Persistence | Spring Data JPA + Hibernate | Hibernate — зрелый ORM с полным user guide и устойчивой экосистемой; JPA удобен для справочников, конфигурации, журналов и северной модели. citeturn0search1turn0search13 |
| БД | PostgreSQL | Подходит для транзакционной модели + time-range partitioning + опциональной logical replication; replication полезна для read-only узлов, но не должна быть обязательной в фазе 1. citeturn0search3turn0search11turn0search7turn0search19 |
| Миграции схемы | Flyway | Версионированные миграции выполняются exactly once и отслеживаются через schema history с checksum. citeturn1search0turn1search20 |
| Южный DLMS/COSEM | Gurux.DLMS for Java | Есть официальные материалы для Java/DLMS, примеры чтения счётчиков и явное различение HDLC/WRAPPER. citeturn3search0turn3search1turn3search3 |
| Serial/RS-485 | jSerialComm | Кроссплатформенный доступ к serial-портам без тяжёлой внешней обвязки, удобен для Linux-based deployment. citeturn3search2turn3search8turn3search12 |
| Метрики | Micrometer + Prometheus | Micrometer — базовая метрика экосистемы Spring, есть официальный реестр Prometheus. citeturn1search6turn1search2 |
| Трейсы | OpenTelemetry | Официальный Java SDK/agent, уместен для трассировки вызовов и долгих операций опроса. citeturn1search3turn1search7turn1search11 |
| Тесты интеграции | Testcontainers | Хороший базовый стандарт для тестов Spring Boot + PostgreSQL и окружений-двойников. citeturn1search1turn1search5turn1search17 |

## Целевая архитектура и протоколы обмена

Реализация должна быть разделена на три слоя: **южный протокольный слой** для работы с ПУ по СПОДЭС, **доменный слой хранения и нормализации**, и **северный серверный слой** для выдачи данных по СПОДУС. Такое разделение прямо соответствует стандартной роли ИВКЭ: по отношению к ПУ он клиент, по отношению к ИВК — сервер. СПОДУС также требует отдельные объекты для списка ПУ, списка каналов, политик доступа, обмена с ПУ, статусов и журналов, что в архитектуре естественно превращается в самостоятельные модули доменной модели. fileciteturn0file2

```mermaid
graph LR
    A[ПУ / счётчики] -->|HDLC RS-485 / оптопорт| B[Southbound adapters]
    A -->|WRAPPER TCP/UDP| B

    B --> C[DLMS/COSEM core]
    C --> D[Session manager]
    C --> E[OBIS/COSEM parser]
    D --> F[Polling scheduler]
    E --> G[(PostgreSQL)]
    F --> G

    H[Admin REST/API] --> F
    H --> I[Config service]
    I --> G

    G --> J[SPODUS object model]
    J --> K[Northbound SPODUS server]
    K --> L[ИВК / верхний уровень]

    C --> M[Raw exchange log]
    M --> G

    N[Actuator + Micrometer + OTel] --> O[Prometheus/Grafana/Collector]
```

Компонентный состав ниже — целевой для первой промышленной версии.

| Компонент | Обязанности | Внешний API | Внутренние интерфейсы |
|---|---|---|---|
| Southbound Adapter | Работа с RS-485/TCP/UDP, открытие/закрытие канала, таймауты, reconnect | Serial port / TCP socket / UDP socket | `ChannelDriver`, `FrameTransport` |
| DLMS/COSEM Core | AARQ/AARE, GET/SET/ACTION, block transfer, selective access, release/disconnect | Нет прямого внешнего API | `DlmsSession`, `DlmsClientFacade` |
| Protocol Profile Layer | Правила СПОДЭС: client IDs, OBIS mapping, meter capabilities, security suites | Нет | `SpodesProfile`, `AssociationPolicy` |
| Polling Scheduler | Периодические и адресные задания, retry/backoff, window control | Admin REST; internal task queue | `PollPlanService`, `TaskExecutor` |
| Parser/Normalizer | Преобразование COSEM/OBIS в доменную модель, шкалы, коэффициенты, статусы | Нет | `ProfileParser`, `EventMapper`, `RegisterMapper` |
| Persistence Layer | Хранение конфигурации, сырых обменов, интервалов, регистров, событий, журналов | SQL/JPA | `Repository`/`DAO` |
| SPODUS Model Service | Формирование объектной модели ИВКЭ из БД | Нет | `SpodusObjectProvider`, `SelectiveAccessResolver` |
| Northbound SPODUS Server | DLMS/COSEM-server для ИВК, TCP 4059, direct channel 4065 | DLMS/COSEM over TCP | `AssociationHandler`, `ObjectReadHandler` |
| Direct Channel Gateway | Проксирование HDLC-кадров к конкретному ПУ по `direct_id` | HDLC over TCP:4065 | `RouteResolver`, `PassthroughProxy` |
| Security Service | Хранение секретов, политика доступа, аудит НСД, ротация ключей | Admin secure API | `SecretProvider`, `AuditWriter` |
| Observability & Ops | Health, metrics, traces, audit dashboards | Actuator/metrics/logs | `MeterRegistry`, `Tracer`, `AuditExporter` |

СПОДЭС-часть протокола должна учитывать, что для serial/HDLC и WRAPPER/IP установление сеанса не идентично. Практически это означает два transport-профиля поверх единого прикладного движка: **HDLC profile** с канальной инициализацией и **WRAPPER profile** для IP-соединения, но с общим DLMS/COSEM-сеансом, общей моделью ассоциации и общей обработкой GET/SET/ACTION. Примеры Gurux и форумные материалы показывают именно такое разделение — выбор `InterfaceType.HDLC` либо WRAPPER на уровне клиента, а не переписывание всей прикладной логики. citeturn3search0turn3search3

```mermaid
sequenceDiagram
    autonumber
    participant Sch as Планировщик
    participant Cli as Southbound DLMS client
    participant M as ПУ
    participant DB as БД

    Sch->>Cli: task(meter, script, channel)
    alt HDLC
        Cli->>M: open serial / connect
        Cli->>M: SNRM
        M-->>Cli: UA
    else WRAPPER
        Cli->>M: open TCP/UDP
    end

    Cli->>M: AARQ(client_id, auth/security)
    M-->>Cli: AARE

    loop script items
        Cli->>M: GET / SET / ACTION
        M-->>Cli: Result / DataBlock
        Cli->>DB: save raw exchange
        Cli->>DB: save parsed values/events/status
    end

    opt graceful close
        Cli->>M: RLRQ / DISC
        M-->>Cli: RLRE / UA
    end
```

Для северного направления проект должен реализовать не “произвольное REST API”, а именно сервер СПОДУС. Это значит, что модель ИВКЭ должна отдаваться как набор COSEM-объектов, а сервер должен обслуживать запросы ИВК к конфигурационным объектам, заданиям обмена, статусам и профилям данных; отдельно должен поддерживаться прямой канал доступа к ПУ. В СПОДУС явно заданы объекты `0.0.94.7.128.255` (конфигурируемый список ПУ), `129.255` (таблица прямого канала), `130.255` (список каналов), `131.255` (обнаруженные ПУ), `132.255` (политики доступа), `133.255` (обмен с ПУ), `134.255` (таблица статусов), `135.255` (журнал статусов обмена), `136.255` (журнал корректировки объектов). fileciteturn0file2

```mermaid
sequenceDiagram
    autonumber
    participant IVK as Верхний уровень
    participant Srv as SPODUS server
    participant DB as БД
    participant Gw as Direct channel gateway
    participant M as ПУ

    IVK->>Srv: TCP connect :4059
    IVK->>Srv: AARQ(client_id 16/32/48)
    Srv-->>IVK: AARE

    IVK->>Srv: GET / SelectiveAccess to SPODUS objects
    Srv->>DB: read statuses, journals, profiles, config
    DB-->>Srv: domain data
    Srv-->>IVK: GET-Response / DataBlock

    opt direct access
        IVK->>Srv: TCP connect :4065
        IVK->>Gw: HDLC frame to direct_id
        Gw->>M: route to meter/channel
        M-->>Gw: reply
        Gw-->>IVK: routed HDLC reply
    end
```

Псевдокод южного ядра в первом приближении должен быть примерно таким:

```text
poll(task):
  meter = meterRepo.get(task.meterId)
  channel = channelResolver.resolve(meter, task.channelPolicy)
  access = accessPolicyResolver.resolve(meter, task.connectionType)

  transport = transportFactory.open(channel)
  session = dlmsSessionFactory.create(transport, access)

  try:
      if channel.transport == HDLC:
          session.linkOpen()          // SNRM/UA or equivalent
      session.associate()             // AARQ/AARE

      for op in task.script:
          raw = session.execute(op)   // GET/SET/ACTION + block transfer/selective access
          saveRaw(raw)
          parsed = parser.parse(op, raw, meter.typeProfile)
          saveParsed(parsed)

      markTaskSuccess()
  catch transientError:
      retryWithBackoff()
  catch authOrProtocolError:
      quarantineMeterAndRaiseAlarm()
  finally:
      session.closeGracefully()
      transport.close()
```

## Пофазный план реализации

Оценка ниже дана при следующих предположениях: 3–5 моделей ПУ, один тип верхнего уровня, одна основная БД PostgreSQL, без geo-distributed HA, со стендом из реальных ПУ или полнофункциональных эмуляторов, с доступом к security credentials и согласованным baseline по стандартам не позднее конца первой фазы. Если baseline затянется либо появится широкая матрица приборов, диапазон нужно расширять минимум на 15–30%. Это оценка для планирования, не для контракта fixed-price.

| Фаза | Задачи | Оценка, чел.-дн. | Зависимости | Критерии приёмки |
|---|---|---:|---|---|
| Инициация и фиксация baseline | Анализ стандартов; фиксация версии СПОДЭС/СПОДУС; матрица ПУ; адресация; security baseline; NFR/SLA; тестовая матрица | 12–20 | Нет | Согласован artefact set, backlog, список open issues, архитектурное решение approved |
| Каркас платформы | Spring Boot каркас; конфигурация контуров; PostgreSQL; Flyway; basic admin API; Actuator; CI pipeline | 12–18 | Фаза 1 | Приложение поднимается, миграции применяются, health/metrics доступны |
| Южный протокол и каналы | Channel adapters RS-485/TCP/UDP; session manager; HDLC/WRAPPER transport; DLMS client facade; retry/backoff; raw logging | 28–42 | Фаза 2 + baseline доступа | Стабильный обмен минимум с 1 моделью ПУ по HDLC и 1 по WRAPPER |
| Парсинг и доменная модель | OBIS/COSEM mapping; нормализация; интервальные данные; регистры; события; статусы; коэффициенты и масштабы | 20–32 | Фаза 3 | Данные корректно сохраняются и повторно читаются; есть сверка с эталоном |
| Северный СПОДУС | Серверный DLMS/COSEM; объекты ИВКЭ; selective access; direct channel; инициативные сообщения; журналы СПОДУС | 24–36 | Фаза 4 | Верхний уровень читает объекты ИВКЭ и получает ответы по СПОДУС |
| Безопасность и эксплуатационная готовность | Политики доступа; хранение секретов; аудит НСД; time sync logic; backup policy; observability; операционные runbooks | 16–26 | Фазы 2–5 | Пройдены security checklist, включены audit/log/trace/metrics, описаны процедуры эксплуатации |
| Тесты и приёмка | Unit/integration; protocol conformance; стендовые тесты; нагрузка; отказоустойчивость; ПМИ/отчётность | 24–38 | Все предыдущие | Пройдены согласованные сценарии, сформирован отчёт для ввода/пилота |
| Пилот и промышленный запуск | Pilot on limited meter set; tuning; bugfix; go-live; knowledge transfer | 19–23 | Фаза 7 | Пилот принят, ошибок класса Sev-1/2 нет, эксплуатация обучена |

**Итого:** ориентир **155–235 чел.-дн.**

```mermaid
timeline
    title Пофазный план реализации
    Недели 1-2 : Инициация и фиксация baseline
    Недели 3-4 : Каркас платформы и инфраструктуры
    Недели 5-8 : Южный протокол и каналы HDLC/WRAPPER
    Недели 7-10 : Парсинг, нормализация и модель хранения
    Недели 9-12 : Северный СПОДУС и direct channel
    Недели 11-14 : Безопасность, observability, hardening
    Недели 13-16 : Интеграционные, стендовые и нагрузочные тесты
    Недели 17-22 : Пилот, стабилизация и промышленный запуск
```

Практически по организации работ я бы запускал проект в таком порядке: сначала заморозить baseline и каркас, затем как можно раньше вывести **вертикальный срез** “один ПУ → один сценарий опроса → запись в БД → ответ по одному объекту СПОДУС”. Это резко снижает риск архитектурной ошибки. После этого масштабировать матрицу ПУ, журналы, selective access, статусы, инициативные события и hardening.

## Данные, тестирование, CI/CD, мониторинг и безопасность

Для БД рекомендую не смешивать всё в одну «универсальную таблицу значений». На практике лучше работает **двухконтурное хранение**: короткоживущий слой сырых обменов для трассировки и повторного парсинга, и нормализованный слой для предметных запросов. Это особенно важно в проектах со счётчиками: когда в одном релизе вы неправильно интерпретировали один OBIS или одно поле профиля данных, возможность перепарсить сырую сессию без повторного опроса экономит недели. Для роста объёма нужно с самого начала использовать partitioning по времени на таблицах сырых обменов, интервальных профилей и событий. PostgreSQL поддерживает и репликационные сценарии, но их лучше включать как операционную опцию, а не как обязательную часть первой фазы. citeturn0search3turn0search11turn0search7

```mermaid
erDiagram
    METER_TYPE ||--o{ METER : classifies
    CHANNEL ||--o{ METER_BINDING : provides
    METER ||--o{ METER_BINDING : uses
    METER ||--o{ ACCESS_POLICY : secured_by
    METER ||--o{ POLL_PLAN : polled_by
    POLL_PLAN ||--o{ POLL_TASK : generates
    METER ||--o{ DLMS_SESSION_LOG : has
    METER ||--o{ RAW_EXCHANGE : produces
    METER ||--o{ INTERVAL_READING : reports
    METER ||--o{ REGISTER_SNAPSHOT : reports
    METER ||--o{ METER_EVENT : emits
    SPODUS_REQUEST_LOG }o--|| METER : targets

    METER_TYPE {
      bigint id PK
      varchar vendor
      varchar model
      varchar spodes_profile
    }
    METER {
      bigint id PK
      varchar meter_id
      varchar serial_no
      varchar logical_name
      bigint meter_type_id FK
      varchar status
    }
    CHANNEL {
      bigint id PK
      varchar kind
      varchar endpoint
      varchar transport
      varchar params_json
    }
    METER_BINDING {
      bigint id PK
      bigint meter_id FK
      bigint channel_id FK
      integer direct_id
      varchar physical_address
    }
    ACCESS_POLICY {
      bigint id PK
      bigint meter_id FK
      integer client_id
      integer security_suite
      varchar secret_ref
    }
    POLL_PLAN {
      bigint id PK
      bigint meter_id FK
      varchar plan_type
      varchar cron_expr
      varchar script_json
    }
    POLL_TASK {
      bigint id PK
      bigint poll_plan_id FK
      timestamptz scheduled_at
      varchar state
    }
    RAW_EXCHANGE {
      bigint id PK
      bigint meter_id FK
      timestamptz ts_utc
      varchar transport
      bytea request_bytes
      bytea response_bytes
      varchar result_code
    }
    INTERVAL_READING {
      bigint id PK
      bigint meter_id FK
      timestamptz interval_start_utc
      integer period_minutes
      varchar obis
      numeric value
      varchar quality
    }
    REGISTER_SNAPSHOT {
      bigint id PK
      bigint meter_id FK
      timestamptz ts_utc
      varchar obis
      numeric value
      varchar unit
    }
    METER_EVENT {
      bigint id PK
      bigint meter_id FK
      timestamptz event_ts_utc
      varchar event_code
      varchar source_obis
      jsonb payload
    }
```

SQL-скелет первой версии:

```sql
create table meter_type (
    id bigserial primary key,
    vendor varchar(64) not null,
    model varchar(128) not null,
    category varchar(16),
    spodes_profile varchar(64),
    unique (vendor, model)
);

create table meter (
    id bigserial primary key,
    meter_id varchar(64) not null unique,
    serial_no varchar(64),
    logical_name varchar(32),
    meter_type_id bigint not null references meter_type(id),
    installed_at timestamptz,
    status varchar(32) not null default 'NEW'
);

create table channel (
    id bigserial primary key,
    kind varchar(32) not null,           -- RS485 / TCP / UDP / OPTICAL
    transport varchar(16) not null,      -- HDLC / WRAPPER
    endpoint varchar(256) not null,      -- ttyS0 / host:port / etc
    params_json jsonb not null default '{}'::jsonb
);

create table meter_binding (
    id bigserial primary key,
    meter_id bigint not null references meter(id),
    channel_id bigint not null references channel(id),
    direct_id integer,
    physical_address varchar(64),
    unique (meter_id, channel_id)
);

create table access_policy (
    id bigserial primary key,
    meter_id bigint not null references meter(id),
    client_id integer not null,
    security_suite integer not null default 0,
    secret_ref varchar(256) not null,
    auth_mode varchar(32) not null,
    unique (meter_id, client_id)
);

create table poll_plan (
    id bigserial primary key,
    meter_id bigint not null references meter(id),
    plan_type varchar(32) not null,      -- SCHEDULED / ADHOC / ONDEMAND
    cron_expr varchar(64),
    script_json jsonb not null,
    enabled boolean not null default true
);

create table poll_task (
    id bigserial primary key,
    poll_plan_id bigint not null references poll_plan(id),
    scheduled_at timestamptz not null,
    started_at timestamptz,
    finished_at timestamptz,
    state varchar(32) not null,
    error_text text
);

create table raw_exchange (
    id bigserial not null,
    meter_id bigint not null references meter(id),
    ts_utc timestamptz not null,
    transport varchar(16) not null,
    request_bytes bytea,
    response_bytes bytea,
    result_code varchar(64),
    primary key (id, ts_utc)
) partition by range (ts_utc);

create table interval_reading (
    id bigserial not null,
    meter_id bigint not null references meter(id),
    interval_start_utc timestamptz not null,
    period_minutes integer not null,
    obis varchar(32) not null,
    value numeric(24,8) not null,
    quality varchar(32),
    primary key (id, interval_start_utc)
) partition by range (interval_start_utc);

create table meter_event (
    id bigserial not null,
    meter_id bigint not null references meter(id),
    event_ts_utc timestamptz not null,
    event_code varchar(64) not null,
    source_obis varchar(32),
    payload jsonb,
    primary key (id, event_ts_utc)
) partition by range (event_ts_utc);

create index ix_interval_reading_meter_time on interval_reading (meter_id, interval_start_utc desc);
create index ix_meter_event_meter_time on meter_event (meter_id, event_ts_utc desc);
create index ix_raw_exchange_meter_time on raw_exchange (meter_id, ts_utc desc);
```

Тестовую стратегию нужно строить не вокруг одного “happy path”, а вокруг нескольких уровней контроля.

| Уровень | Что проверяем | Инструменты | Критерий |
|---|---|---|---|
| Unit | Парсинг OBIS/COSEM, маппинг профилей, retry policy, state machine | JUnit 5, AssertJ | Быстрые детерминированные тесты, покрытие критичных веток |
| Integration | Spring context, БД, миграции, scheduler, northbound handlers | Testcontainers + PostgreSQL | Повторяемый зелёный прогон в CI |
| Protocol conformance | AARQ/AARE, GET/SET/ACTION, block transfer, selective access, HDLC/Wrapper handshakes | Стенд ПУ, трассы, vendor utilities, сертификационная утилита/процессы из СПОДЭС | Совпадение с эталонными сценариями стандартов |
| Device compatibility | Реальные модели ПУ, таймауты, нестабильные линии, масштабирование под матрицу приборов | Стенд с реальными ПУ | Нет regressions по моделям и каналам |
| Load/soak | Массовый плановый опрос, burst запросы верхнего уровня, долговременная стабильность | Gatling/JMeter + synthetic meter simulators | Выполнение SLA без утечек и деградации |
| Failover/recovery | Обрыв связи, потеря БД, повторный запуск, дублирование задач | Fault injection/manual drills | Нет потери идемпотентности и неконтролируемых дублей |

Основание для состава испытательной документации и формального объёма проверок — СТО 34.01-5.1-015-2025; по его логике у вас должны быть не только тесты как код, но и полноценный комплект проектной и эксплуатационной документации, пригодный для приёмки. fileciteturn0file4

По CI/CD и эксплуатации для первой версии я бы не усложнял ландшафт. Нужен один pipeline со стадиями: `build -> unit -> integration -> package -> security checks -> deploy to test -> protocol tests -> release`. Для БД — только управляемые миграции через Flyway; для runtime — Spring Boot Actuator, Micrometer и журналы приложений; для диагностики сложных зависаний и долгих сессий — OpenTelemetry traces. Spring Boot официально поддерживает production-ready endpoints через HTTP/JMX, Flyway ведёт schema history и checksum миграций, Micrometer является стандартным instrumentation layer для Spring Boot, а OpenTelemetry Java покрывает API/SDK и agent-based instrumentation. citeturn0search0turn1search0turn1search20turn1search6turn1search2turn1search7turn1search11

С точки зрения безопасности базовый скелет должен быть таким: раздельные client IDs и политики доступа для СПОДЭС/СПОДУС; secrets не в YAML и не в БД открытым текстом, а через secret store/KMS; обязательный аудит неуспешных соединений; жёсткое разделение operator/admin roles; сегментация сетей southbound и northbound; маскирование секретов в логах; возможность ротации ключей без полного redeploy. Это полностью совпадает с направлением стандартов: СПОДУС требует высокий уровень безопасности для режимов «Считыватель показаний» и «Конфигуратор», фиксацию неуспешных подключений и объект безопасности для смены статических ключей. fileciteturn0file2

## Риски, приоритетные источники и открытые вопросы

Риск-профиль у такого проекта типичный, но довольно жёсткий: главные проблемы почти всегда не в Spring или PostgreSQL, а в **совместимости с реальными ПУ**, в неполноте входных спецификаций и в качестве каналов связи.

| Риск | Вероятность | Влияние | Смягчение |
|---|---:|---:|---|
| Проектный baseline по СПОДЭС/СПОДУС не зафиксирован | Высокая | Высокое | Закрыть в первой фазе отдельным протоколом согласования и freeze list |
| Реальные ПУ отклоняются от стандарта | Высокая | Высокое | Вести per-model compatibility matrix, изолировать vendor quirks в profile layer |
| Не согласованы security suites и ключи | Средняя | Высокое | Security workshop до начала Фазы 3, отдельный secret management plan |
| Нестабильные RS-485/IP каналы | Высокая | Среднее | Retry/backoff, channel health, circuit breaker, ограничение параллелизма per bus |
| В БД попадает слишком много «сырья» | Средняя | Среднее | Разделить retention raw vs parsed, партиционировать, архивировать короткую историю |
| Верхний уровень по-разному трактует СПОДУС | Средняя | Высокое | С самого начала сделать contract tests с конкретным потребителем СПОДУС |
| Нет стенда или доступа к реальным ПУ | Средняя | Очень высокое | Без стенда не обещать fixed deadline; заложить pilot lab до coding freeze |
| Direct channel сделан поверх “грязного” passthrough | Средняя | Среднее | Явно отделить proxy routing и бизнес-сбор, не смешивать с обычным scheduler path |

Приоритетные источники для проекта — только официальные и первичные, в таком порядке.

| Категория | Источник |
|---|---|
| Основной профиль ПУ | СТО 34.01-5.1-006-2023, СПОДЭС v4. fileciteturn0file1 |
| Северная модель ИВКЭ | СТО 34.01-5.1-013-2023, СПОДУС. fileciteturn0file2 |
| Требования к УСД | СТО 34.01-5.1-014-2025. fileciteturn0file3 |
| Типовые требования к ПО ИВК | СТО 34.01-5.1-001-2025. fileciteturn0file0 |
| ПМИ и комплектность испытаний | СТО 34.01-5.1-015-2025. fileciteturn0file4 |
| Каркас приложения | Spring Boot reference / Actuator docs. citeturn0search0turn0search16turn0search12 |
| ORM и persistence | Hibernate ORM user guide / documentation. citeturn0search1turn0search13 |
| DLMS/COSEM Java toolkit | Gurux.DLMS official docs for Java. citeturn3search0turn3search1turn3search3 |
| Serial transport | jSerialComm official wiki. citeturn3search2turn3search8turn3search12 |
| Миграции БД | Flyway official docs. citeturn1search0turn1search4turn1search20 |
| Метрики и трассировка | Micrometer + OpenTelemetry official docs. citeturn1search6turn1search2turn1search7turn1search11 |
| Сетевой стек | RFC Editor / entity["organization","IETF","internet standards body"]: TCP RFC 9293, UDP RFC 768, IPv4 RFC 791, IPv6 RFC 8200. citeturn2search0turn2search1turn2search2turn2search3 |

Открытые вопросы и ограничения на текущий момент коротко такие: **неуточнены** project-specific версии и приложения стандартов, точная матрица ПУ и их security capabilities, правила адресации HDLC/Wrapper/direct channel, требования к ключам и KMS, SLA/нагрузочный профиль, а также конкретный стенд и приёмочные сценарии с верхним уровнем. До закрытия этих вопросов отчёт пригоден для архитектурного и организационного планирования, но не для контракта с жёсткой сметой и жёстким go-live date. Самая простая и здравая следующая инженерная линия — зафиксировать baseline, за две-три недели собрать vertical slice, а затем наращивать совместимость и испытания.