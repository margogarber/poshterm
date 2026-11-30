# UML-діаграми PoshTerm

| Лаба | Діаграма | Файл |
|---|---|---|
| 2 | Варіанти використання | `lab2-usecase.png` (джерело `src/usecase.py`) |
| 2 | Класи предметної області | `lab2-domain.png` (`src/domain.dot`) |
| 2 | Класи реалізованої частини (Repository) | `lab2-implementation.png` (`src/implementation.dot`) |
| 2 | Структура БД (ER) | `lab2-er.png` (`src/er.dot`) |
| 3 | Розгортання | `lab3-deployment.png` (`src/deployment.py`) |
| 3 | Компоненти | `lab3-components.png` (`src/components.dot`) |
| 3 | Послідовність «Виконати команду» | `lab3-seq-run.png` (`src/sequences.py`) |
| 3 | Послідовність «Змінити кольори» | `lab3-seq-colors.png` (`src/sequences.py`) |
| 4 | Класи патерну Strategy | `lab4-strategy.png` (`src/lab4-strategy.dot`) |
| 5 | Класи патерну Command | `lab5-command.png` (`src/lab5-command.dot`) |
| 6 | Класи патерну Abstract Factory (теми) | `lab6-abstract-factory.png` (`src/lab6-abstract-factory.dot`) |
| 7 | Класи патерну Bridge (сесія ↔ бекенд) | `lab7-bridge.png` (`src/lab7-bridge.py` → `src/lab7-bridge.dot`) |
| 8 | Класи патерну Interpreter (підсвічування) | `lab8-interpreter.png` (`src/lab8-interpreter.py`) |
| 8 | Класи патерну Interpreter (міні-мова `:команд`) | `lab8-directives.png` (`src/lab8-interpreter.py`) |
| 9 | Класи архітектури клієнт-сервер | `lab9-architecture.png` (`src/lab9-client-server.py`) |
| 9 | Послідовність «від'єднання і :attach» | `lab9-seq-attach.png` (`src/lab9-client-server.py`) |

Перегенерувати діаграму класів: `dot -Tpng src/domain.dot -o lab2-domain.png` (Graphviz: `brew install graphviz`).
Діаграми лаби 3: `python3 src/deployment.py && python3 src/sequences.py && dot -Tpng src/components.dot -o lab3-components.png`.
Діаграма лаби 4: `dot -Tpng src/lab4-strategy.dot -o lab4-strategy.png`.
Діаграма лаби 5: `dot -Tpng src/lab5-command.dot -o lab5-command.png`.
Діаграма лаби 6: `dot -Tpng src/lab6-abstract-factory.dot -o lab6-abstract-factory.png`.
Діаграма лаби 7: `python3 src/lab7-bridge.py`.
Діаграми лаби 8: `python3 src/lab8-interpreter.py`.
Діаграми лаби 9: `python3 src/lab9-client-server.py`.
