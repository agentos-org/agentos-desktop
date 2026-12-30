## Summary

Describe the change and its user-visible effect.

## Motivation

Why is this change needed? Link the related issue if one exists.

## Validation

List the relevant build or test commands you ran and summarise their results.

```
flutter analyze --no-pub
flutter test
```

## Checklist

- [ ] `flutter analyze` reports no errors
- [ ] `flutter test` passes for the code I touched
- [ ] I added or updated tests for behaviour changes
- [ ] Code comments are written in English
- [ ] `pubspec.lock` is committed if `pubspec.yaml` changed
