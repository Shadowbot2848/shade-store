# Shade Store : mise en ligne (Supabase + Vercel)

Tout est déjà dans ce dossier. Ordre à suivre : **1. Supabase → 2. GitHub → 3. Vercel → 4. Devenir administrateur**.

## 1. Supabase (base de données + comptes)
1. supabase.com → **New project** (région Europe), notez le mot de passe de la base.
2. **SQL Editor → New query** → collez tout `supabase/schema.sql` → **Run**. Réponse attendue : « Success. No rows returned ». Le script peut être relancé sans danger.
3. **Authentication → Providers** : *Email* est actif par défaut. Pour la connexion par téléphone, activez *Phone* et branchez un fournisseur SMS (Twilio, MessageBird, Vonage…) en vérifiant qu'il couvre votre pays. Sans cela, seuls les e-mails fonctionnent.
4. **Authentication → Email Templates** : dans **Confirm signup** ET **Magic Link**, remplacez le contenu par :
   ```html
   <h2>Votre code Shade Store</h2>
   <p>Code de vérification : <strong>{{ .Token }}</strong></p>
   <p>Il expire dans 1 heure.</p>
   ```
5. **Project Settings → Authentication → SMTP Settings** : branchez un SMTP (Resend, Brevo…). Le service d'e-mail intégré de Supabase est limité et réservé aux tests.
6. **Authentication → URL Configuration** : *Site URL* = l'adresse Vercel obtenue à l'étape 3.
7. **Project Settings → API** : copiez **Project URL** et la clé **anon / public** (ou *publishable*). **Ne copiez jamais** la clé `service_role` / `secret` : le site la refuse.

## 2. GitHub
Créez un dépôt, puis **Add file → Upload files** et glissez le **contenu** de ce dossier (`api`, `public`, `src`, `supabase`, `test`, `package.json`, `vercel.json`…) → **Commit changes**.

## 3. Vercel (https://vercel.com/new)
1. Importez le dépôt GitHub. Aucun réglage de build.
2. Avant de cliquer sur **Deploy**, ouvrez **Environment Variables** et ajoutez :

| Nom | Valeur |
|---|---|
| `SUPABASE_URL` | Project URL (ex. `https://abcd1234.supabase.co`) |
| `SUPABASE_ANON_KEY` | clé anon / public |

   (Après coup : *Project → Settings → Environment Variables*, puis *Deployments → … → Redeploy*.)
3. **Deploy**. Notez l'adresse `https://…vercel.app` et collez-la dans *Site URL* (Supabase, étape 6).

> Le plan gratuit **Vercel Hobby est réservé à un usage non commercial** : pour une boutique, prévoyez le plan Pro.

## 4. Devenir administrateur
1. Sur le site : onglet **Compte** → entrez votre e-mail → saisissez le code reçu.
2. Dans Supabase **SQL Editor**, lancez (avec votre e-mail ou numéro) : `select public.make_admin('votre@email.com');`
3. Rechargez le site : l'onglet **Admin** apparaît (liste des commandes, changement d'état).

## Ce que fait chaque partie
- **Prix** : table `products` (modifiable dans *Table Editor*). Le site les lit au démarrage et le serveur les **recalcule à chaque commande** (rien n'est accepté depuis le navigateur).
- **Remise membre** : −10 % sur chaque 5ᵉ commande validée (état « Paiement vérifié » ou après), fruits à partir de 3 000 FCFA, comptes vérifiés uniquement. Réglable dans la table `settings`.
- **Invités** : peuvent commander sans compte, et suivre avec le numéro de commande (`SH-XXXXXX`).
- **Pseudo Roblox** : vérifié via les API officielles Roblox (`api/roblox/user.js`).
- **WhatsApp / Messenger** : la commande est d'abord enregistrée, puis le récapitulatif (avec totaux serveur) est envoyé.

## Tests (`npm test`)
9 tests : Roblox, `/api/config`, contrôles statiques du SQL, et le vrai `index.html` exécuté dans un faux navigateur avec un faux Supabase (commande invité, erreurs, compte/OTP, remise, admin, suivi, mode local sans Supabase).
**Non testé ici** : l'exécution du SQL sur un vrai Supabase, l'envoi réel des e-mails/SMS et les appels réels à Roblox.
