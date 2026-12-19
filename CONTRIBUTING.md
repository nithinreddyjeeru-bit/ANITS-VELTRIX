# Contributing to ANITS VELTRIX

Start with the [local setup](README.md#run-locally). For large changes, open an issue describing the student or coordinator workflow you want to improve.

## Before opening a pull request

1. Create a branch from main. Keep unrelated formatting and dependency changes separate.
2. Run `npm test` with Node.js 24. These unit tests use no database or account.
3. Run `npm run lint` and `npm run build` with the development environment configured. Report any failures and indicate whether they also happen on main.
4. Exercise the affected workflow with synthetic data. For registration changes, check both an available event and a duplicate registration. For dashboard changes, verify what each affected role can see.
5. Describe the change, the checks you ran and any remaining limitations. Include redacted before and after screenshots for interface changes.

For database changes, document the upgrade path for existing installations separately from fresh setup. Test against a disposable project and include recovery steps. Keep row-level security enabled.

Never attach real attendance lists, QR codes, session data or environment files. Follow the [security reporting instructions](SECURITY.md) for sensitive issues.
