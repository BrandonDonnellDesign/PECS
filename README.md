# PECS Creator - Communication Board Builder

An accessible PECS (Picture Exchange Communication System) board creator for building visual communication boards. It supports local browser storage and optional Supabase-backed sign-in, cloud sync, and family groups.

## Features

- 🎨 **Visual Board Builder** - Create custom communication boards with drag-and-drop
- 👨‍👩‍👧‍👦 **Family Groups** - Share boards with family using simple invite codes
- 🔊 **Text-to-Speech** - Natural voices with smart selection
- 😊 **Emoji Support** - 500+ emojis in 10+ categories
- 📥 **Export/Import** - Backup and share boards as JSON
- ⏪ **Undo/Redo** - Full history with Ctrl+Z/Y
- 🖨️ **Print Optimized** - Perfect layouts for physical cards
- 🌙 **Dark Mode** - Easy on the eyes
- 📱 **PWA Support** - Install as mobile app
- 🔐 **Google Sign-In** - Quick OAuth authentication
- 📊 **Analytics** - Track usage and patterns
- 🎨 **7 Themes** - Beautiful color schemes
- ⌨️ **Keyboard Shortcuts** - Press `?` to see all shortcuts

## Quick Start

### 1. Clone and Install
```bash
git clone <your-repo-url>
cd pecs-creator
npm install
```

### 2. Set Up Environment
```bash
cp .env.local.example .env.local
```

Edit `.env.local` and add your Supabase credentials:
```env
NEXT_PUBLIC_SUPABASE_URL=your-supabase-url
NEXT_PUBLIC_SUPABASE_ANON_KEY=your-anon-key
```

### 3. Apply Database Migrations

**Note:** Supabase is optional for local board creation. Without Supabase environment variables, the app uses browser local storage; sign-in, cloud sync, and family sharing require Supabase and the migrations below.

**Option A: Using Supabase CLI**
```bash
supabase db push
```

**Option B: Manual in Supabase Dashboard**
1. Go to your Supabase project → SQL Editor
2. Run each migration file in order from `supabase/migrations/`:
   - `20241130000001_add_family_groups.sql`
   - `20241130000002_family_groups_camelcase.sql`
   - `20241130000003_ensure_profiles.sql`
   - `20241130000007_enable_realtime.sql`
   - `20241130000011_add_helper_functions.sql`
   - `20241202000001_add_invite_system.sql`
   - `20241202000002_enable_rls_with_invite_system.sql`
   - `20261226000001_harden_family_member_access.sql`

### 4. Run the App
```bash
npm run dev
```

Open [http://localhost:3000](http://localhost:3000)

## Common Errors & Fixes

### Error: "Error generating invite code"
**Cause:** Migrations not applied yet  
**Fix:** Apply migrations (see step 3 above)

### Error: "infinite recursion detected in policy"
**Cause:** An older database policy set may still be installed.  
**Fix:** Apply the migrations in order, including `20261226000001_harden_family_member_access.sql`, which uses narrowly scoped SECURITY DEFINER helpers to avoid recursive membership-policy checks.

### Security note about family membership

The latest migration re-enables row-level security on `family_members`. Authenticated users can read memberships for groups they belong to; direct table writes are restricted, and role changes are controlled by owners, while admins can manage ordinary member accounts. Group creation, member addition/removal, and invite redemption use SECURITY DEFINER functions that bind the acting identity to `auth.uid()`.

Invite codes are visible only to group owners and admins. Invite redemption is performed through the database function rather than exposing all active codes to every signed-in user.

Apply the new migration to a staging Supabase project first and test membership reads, role changes, invite creation/redemption, member removal, and group deletion with separate owner, admin, member, and unrelated accounts before applying it to production.

## Using the App

### Create Your First Board
1. Sign up or sign in
2. Click "New Board"
3. Add cards with emojis or images
4. Click cards to hear them speak

### Share with Family
1. Go to "Family Groups" tab
2. Click "Create Group"
3. Click "Generate Invite Code"
4. Share the 6-character code (e.g., "ABC123")
5. Family member clicks "Join Group" and enters code
6. Create boards in the group - everyone can edit!

### Keyboard Shortcuts
- `?` - Show all shortcuts
- `Ctrl+Z` - Undo
- `Ctrl+Y` - Redo
- `Ctrl+S` - Save
- `Ctrl+P` - Print
- `Esc` - Close modal

## Google OAuth Setup (Optional)

Google sign-in is handled by Supabase Auth.

1. In [Google Cloud Console](https://console.cloud.google.com), configure the OAuth consent screen.
2. Create an OAuth 2.0 client ID for a web application.
3. Add your app origins (for example, `http://localhost:3000` and your production origin) as authorized JavaScript origins.
4. In Supabase Dashboard → Authentication → Providers → Google, enable Google and copy the Supabase callback URL shown in that provider's setup instructions.
5. Add that **Supabase callback URL** (typically `https://<project-ref>.supabase.co/auth/v1/callback`) to the Google OAuth client's authorized redirect URIs. Do not use your app's `/auth/callback` route as the Google provider callback.
6. Paste the Google client ID and client secret into the Supabase Google provider settings and save.
7. In Supabase Authentication → URL Configuration, set the Site URL to your app origin and add your local and production origins to the redirect allow list. The app redirects back to the current site origin after Google sign-in.

Keep the Google client secret in Supabase provider settings; never add it to `.env.local` or browser code.

## Deployment

### Deploy to Vercel (Recommended)

1. Push code to GitHub
2. Go to [vercel.com](https://vercel.com)
3. Import your repository
4. Add environment variables:
   - `NEXT_PUBLIC_SUPABASE_URL`
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY`
5. Deploy!

### Update Redirect URLs
After deployment, update redirect URLs in:
1. **Supabase Dashboard** → Authentication → URL Configuration
   - Add your production URL
2. **Google Cloud Console** (if using Google OAuth)
   - Add production URL to authorized origins and redirects

## Tech Stack

- **Framework:** Next.js 16 with Turbopack
- **Database:** Supabase (PostgreSQL), optional for local-only use
- **Authentication:** Supabase Auth with Google OAuth
- **Styling:** Tailwind CSS
- **Icons:** Lucide React
- **Deployment:** Vercel

## Project Structure

```
pecs-creator/
├── app/
│   ├── components/        # React components
│   │   ├── Board.tsx     # Main board component
│   │   ├── FamilyGroups.tsx  # Family sharing
│   │   ├── InviteCodeModal.tsx
│   │   ├── JoinGroupModal.tsx
│   │   └── ...
│   ├── services/
│   │   └── supabase.ts   # Database service
│   ├── page.tsx          # Main app page
│   ├── layout.tsx        # App layout
│   └── globals.css       # Global styles
├── supabase/
│   └── migrations/       # Database migrations
├── public/               # Static files
└── README.md            # This file
```

## Database Schema

### Tables
- `profiles` - User profiles
- `boards` - PECS boards
- `family_groups` - Family groups for sharing
- `family_members` - Group membership (RLS enabled; group-scoped access)
- `family_group_invites` - Invite codes (RLS enabled)

### Key Functions
- `create_family_group_with_owner()` - Create group with owner
- `generate_invite_code()` - Generate 6-char invite code
- `join_group_with_code()` - Join group with code
- `remove_family_member()` - Remove member from group

Privileged membership operations use `SECURITY DEFINER` functions with caller identity checks. Read access is controlled by RLS policies.

## Security Model

### `family_members` Table
- **RLS:** Enabled.
- **Read access:** Authenticated users can read memberships only for groups they belong to.
- **Writes:** Direct insert/delete access is revoked. The client can update only the `role` column; owners control role changes, while admins can manage ordinary member accounts.
- **Privileged operations:** Group creation, member addition/removal, and invite redemption use SECURITY DEFINER functions that verify the caller against `auth.uid()`.

### `family_group_invites` Table
- **RLS:** Enabled.
- **Read access:** Limited to owners and admins of the associated group.
- **Create/delete:** Limited to the authenticated creator, who must be an owner or admin.
- **Redemption:** Performed through `join_group_with_code()`, which uses the authenticated user ID rather than trusting a caller-supplied ID.

The hardening migration is checked into the repository but is not automatically applied to a hosted Supabase project by this README update. Test it against a staging database with separate owner, admin, member, and unrelated accounts before production rollout.

## Troubleshooting

### Can't connect to Supabase
- Check `.env.local` has correct URL and key
- Verify Supabase project is active
- Check network connection

### Database errors
- Apply all migrations in order
- Check Supabase logs for details
- Verify tables exist: `SELECT * FROM family_groups;`

### Google Sign-In not working
- Check redirect URLs in Google Console
- Check redirect URLs in Supabase
- Verify OAuth credentials are correct
- Clear browser cache and try again

### Invite codes not working
- Apply migrations (especially `20241202000001`)
- Check function exists: `SELECT * FROM pg_proc WHERE proname = 'generate_invite_code';`
- Verify permissions: `SELECT has_function_privilege('generate_invite_code()', 'execute');`

### Boards not loading
- Check browser console for errors
- Verify user is authenticated
- Check Supabase connection
- Try clearing local storage

## Development

```bash
# Run development server
npm run dev

# Build for production
npm run build

# Start production server
npm start

# Run Supabase locally (optional)
npx supabase start
```

## Contributing

Contributions are welcome! Please:
1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Test thoroughly
5. Submit a pull request

## License

MIT License - feel free to use this project for personal or commercial purposes.

## Support

For issues and questions:
- Check this README first
- Search existing GitHub issues
- Open a new issue with details
- Include error messages and steps to reproduce

## Acknowledgments

Built with ❤️ for accessible communication. Special thanks to the open-source community for the amazing tools and libraries.

---

**Ready to get started?** Follow the Quick Start guide above and you'll be creating communication boards in minutes! 🎉
