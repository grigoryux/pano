## What changes for the person using PANO / Что изменится для человека

<!-- In the words of the app's window. / Словами окна программы. -->

## Why / Корень проблемы

<!-- The root cause of the bug, or why this is needed. / Корень ошибки или зачем это нужно. -->

## Checked / Проверено

- [ ] `bash mac/scripts/gate.sh` (with your `MONITOR_SIGNING`) ends with `TRUE_EXIT=0`
- [ ] every new button has a test with a real click / у каждой новой кнопки — тест с настоящим нажатием
- [ ] no new private API; no app names, window titles or profile names in the event log / без новых закрытых вызовов; в журнале нет имён программ, заголовков окон и имён профилей
