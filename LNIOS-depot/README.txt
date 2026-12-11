LNI OS 1
========

OS Lua pour OpenComputers Reboot : installateur graphique bilingue, bureau,
connexion serveur, Store, calculatrice et bloc-notes. L'installateur crée le
système sous /LNI (System, Users, Apps, Temp, Config et Cache).

Installation
------------
Dans OpenOS, exécutez :

   wget -f https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/install.lua /tmp/lnios-install.lua
   lua /tmp/lnios-install.lua

Après le redémarrage, OpenOS reste le système de démarrage : lancez LNI OS avec
`lua /LNI/main.lua`. L'installateur ne remplace pas le chargeur de démarrage
OpenOS.

L'installateur conserve les fichiers historiques sous
/home/LeNoobInconnuOS et ne les supprime pas. La première installation exige
une connexion au Worker configuré. L'activation et chaque connexion échouent
si le Worker ne confirme pas la licence et le compte.

API et déploiement
------------------
Le client utilise l'URL configurée dans
/LNI/System/cloud-config.lua; la valeur du dépôt est
https://lnios-api.contact-lenoobinconnu.workers.dev.
Cette valeur ne prouve pas que le domaine ou le Worker sont déployés. La base
D1, les secrets et le domaine doivent être configurés séparément; voir
cloudflare/README.md. Les clés d'administration et de signature ne sont
jamais incluses dans ce dépôt.

Le Worker fournit les routes /api/license/verify, /api/license/activate,
/api/user/register, /api/user/login, /api/apps/list et /api/update/check, ainsi
que des routes /api/admin/* protégées par ADMIN_TOKEN. Les anciennes routes
/v1/account/*, /v1/files/* et /v1/devices/* restent disponibles pour la
synchronisation de compte existante.

Sécurité
--------
Les mots de passe sont hachés côté serveur avec PBKDF2-SHA-256. Le fichier
/LNI/Users/users.db ne contient ni mot de passe ni clé de licence. La licence
locale n'est qu'un cache : une activation ou une connexion n'est jamais
acceptée sans réponse positive du Worker. La Data Card OpenSecurity est
nécessaire pour calculer l'identifiant matériel et vérifier les applications
du catalogue Worker.

Un propriétaire pouvant modifier l'interpréteur ou les fichiers Lua peut
contourner tout contrôle exécuté sur son ordinateur. Le serveur reste l'autorité
pour l'activation et la connexion, mais le client ne peut pas garantir à lui
seul l'absence de modification locale. La compatibilité Minecraft 1.21.11 /
OpenComputers Reboot doit encore être validée dans un environnement de jeu.

Applications
------------
Les applications sont installées dans /LNI/Apps et les manifestes locaux du
Store se trouvent dans /LNI/StoreApps. Les applications tierces sont chargées
dans un environnement Lua limité. L'API `api.readData`, `api.writeData`,
`api.listData` et `api.removeData` donne à chaque application un espace de
données séparé sous /LNI/Users.
