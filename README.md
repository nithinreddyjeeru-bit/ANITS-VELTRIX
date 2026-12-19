# ANITS VELTRIX

ANITS VELTRIX is a campus events platform. Students can discover events, form teams and track certificates. Club coordinators can manage registrations and check attendance with QR codes.

## Run locally

Use Node.js 24, npm and an empty Supabase development project. Keep student records and production credentials out of local fixtures.

1. Clone the repository and install the locked dependencies.

   ```sh
   git clone https://github.com/nithinreddyjeeru-bit/ANITS-VELTRIX.git
   cd ANITS-VELTRIX
   npm ci
   ```

2. In the new project's SQL Editor, run [full-schema.sql](supabase/full-schema.sql) once from top to bottom. It includes the older patches. Skip the other SQL files for a fresh install.
3. In Supabase Storage, set the recommended upload limits for avatars (2 MB), banners (5 MB) and certificates (10 MB). Restrict uploads to images for avatars and banners, and images or PDFs for certificates.
4. Copy [.env.example](.env.example) to `.env.local`. Fill in the project URL and publishable key from the same Supabase project. These values reach the browser. Never use a secret or service role key here.
5. Run `npm run dev` and open [localhost:3000](http://localhost:3000). Verify the home page loads and try browsing events. A fresh database may have no events yet.

Signup requires an `@anits.edu.in` address. Use an authorized test account for signed-in checks. If the client reports an invalid URL or key, check for empty values and restart the dev server after editing the environment file.

## Project map

| Location | What to look for |
| --- | --- |
| [src/app](src/app) | Next.js App Router pages and layouts |
| [src/lib](src/lib) | Supabase client, authentication, user roles and XP rules |
| [src/proxy.ts](src/proxy.ts) | Request handling and route access checks |
| [supabase](supabase) | Database definitions and historical patches |

## Contributing

See the [contributor guide](CONTRIBUTING.md) for checks and pull request guidance. Read [SECURITY.md](SECURITY.md) before reporting a vulnerability.

## Roadmap

Ideas for future contributions include event recommendations, campus chat, internships and student skill profiles. Open an issue to discuss scope before implementation.
