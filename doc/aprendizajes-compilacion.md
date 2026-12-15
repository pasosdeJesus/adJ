# Aprendizajes de compilación de paquetes de adJ

Patrones y procedimientos recopilados durante una sesión de compilación.
Los ejemplos concretos corresponden a la versión 7.9, pero los patrones
aplican a cualquier versión.

---

## 1. Desajuste WANTLIB entre árbol de ports y paquetes instalados

**Patrón**: cuando el árbol `/usr/ports` se actualiza (p. ej. por CVS) más
allá de los paquetes ya instalados, `make package` falla al final con un
error tipo `wantlib-args` o `Libraries in packing-lists ... don't match`.
El diff muestra que el porte espera una versión de biblioteca compartida
más nueva que la instalada (p. ej. `-W foo.x.y` vs `+W foo.x.z`).

**Detección**: buscar en la bitácora `wantlib-args` o `doesn't match`.

**Resolución**: compilar e instalar la biblioteca base desde ports, porque
el mirror de la versión estable no trae las versiones nuevas (`pkg_add -u`
responde "up to date"). El orden importa según dependencias.

**Ejemplo (7.9)**:

```
doas sh -c 'cd /usr/ports/devel/pcre2 && make install'     # 10.44 -> 10.48
doas sh -c 'cd /usr/ports/lang/tcl/8.6 && make install'    # 8.6.16 -> 8.6.17
doas sh -c 'cd /usr/ports/x11/tk/8.6 && make install'      # 8.6.16 -> 8.6.17
```

---

## 2. Dependencia circular entre paquetes

**Patrón**: dos paquetes que se dependen mutuamente (uno es dependencia
inversa del otro) no se pueden actualizar con `make install` por separado.
`pkg_add` falla con `NOT MERGING: can't find update for ...`, porque al
actualizar A detecta que B (instalado) depende de la versión vieja de A.

**Resolución**: borrar primero el dependiente inverso, actualizar el
paquete base y luego recompilar el dependiente.

**Ejemplo (7.9)**: `tcl` ↔ `tk`.

```
doas pkg_delete tk-8.6.16                 # rompe la circularidad
doas sh -c 'cd /usr/ports/lang/tcl/8.6 && make install'
doas sh -c 'cd /usr/ports/x11/tk/8.6 && make install'
```

---

## 3. Desajuste de handshake de Perl (módulos XS)

**Patrón**: tras actualizar Perl, los módulos XS compilados contra el Perl
anterior fallan al cargar con `loadable library and perl binaries are
mismatched (got handshake key ...)`. `make` NO recompila si el `.so` ya
instalado es más reciente que la fuente, por lo que un simple
`make install` no basta.

**Resolución**: borrar el módulo y sus dependientes inversos en cascada,
luego recompilar con `make clean && make install` en orden de dependencia.

**Ejemplo (7.9)**: `p5-DBD-SQLite` (módulo XS) bloqueaba la configuración
de `p5-Mail-SpamAssassin`.

```
doas pkg_delete p5-Mail-SpamAssassin p5-Mail-DMARC p5-DBD-SQLite
doas sh -c 'cd /usr/ports/databases/p5-DBD-SQLite && make clean && make install'
doas sh -c 'cd /usr/ports/mail/p5-Mail-DMARC && make clean && make install'
doas sh -c 'cd /usr/ports/mail/p5-Mail-SpamAssassin && make clean && make install'
```

---

## 4. La función `paquete` de `distribucion.sh` no instala

**Patrón**: `paquete <nombre>` ejecuta `make -j4` + `make package`
(compila y empaqueta), pero NO `make install`. Por tanto, las bibliotecas
base deben estar ya instaladas en la máquina ANTES de correr
`distribucion.sh`; de lo contrario los paquetes dependientes fallan en
`make package` por el desajuste descrito en el patrón 1.

---

## 5. Puertos `mystuff` vs árbol estándar

**Patrón**: los puertos con parches propios de adJ (en
`arboldes/usr/ports/mystuff`) deben mantenerse sincronizados con la
versión del puerto estándar en `/usr/ports`. Si quedan desalineados,
`make package` falla con `Dependency ... doesn't match FULLPKGNAME: ...`,
porque las autodependencias resuelven contra la versión estándar.

**Resolución (rápida)**: en vez de sincronizar archivo por archivo,
reemplazar el puerto mystuff completo con el estándar:

    cp -R /usr/ports/databases/postgresql \
        arboldes/usr/ports/mystuff/databases/postgresql

y luego `diff -r` entre ambos para identificar los cambios propios de adJ
(p. ej. `pkg/postgresql.rc` con `daemon` → `servicio`). Para cada archivo
que difiera: rehacer el cambio sobre la nueva versión, o restaurarlo si en
la versión nueva no hubo modificación de ese archivo.

**Ejemplo (7.9)**: `databases/postgresql` mystuff estaba en 17.9 mientras
el estándar iba en 18.6. Se alineó a 18.6 y se conservó
`pkg/postgresql.rc` con `servicio`.

---

## 6. Dependientes de una biblioteca con bump de versión menor

**Patrón**: un bump de la versión *menor* de una biblioteca compartida
(p. ej. `0.7` → `0.9`) es compatible en tiempo de ejecución; no es
necesario recompilar todos sus dependientes. Basta incluir en
`autoPaquetes` la biblioteca base (y las que sí cambien de ABI).

**Ejemplo (7.9)**: al subir `pcre2` de 10.44 a 10.48, no hizo falta
recompilar los ~33 dependientes; solo `pcre2`, `tcl` y `tk`.

---

## 7. Nota operativa del agente

Las particularidades de la VM de desarrollo con IA (bloqueo de `doas`,
topología vmd/NFS, rutas del NFS) están en
[aprendizajes-entorno-vm.md](aprendizajes-entorno-vm.md), producido por el motor
`vm` de `m` (`m eng:vm:super:prep`). Aquí sólo quedan patrones que valen
para cualquier máquina.

---

## 8. Retroportar un porte a *current* (versión más nueva que la rama)

**Patrón**: cuando se quiere subir un porte a una versión que solo existe
en *current* (no en la rama estable, p. ej. `TOPENBSD_7_9`), no basta con
actualizar el porte en `mystuff`. El árbol estándar `/usr/ports/<porte>`
debe actualizarse también con `cvs up -A` (pasa de la etiqueta estable a
HEAD). Si no, las autodependencias entre subpaquetes (en particular el
paquete `debug-*` generado por `DEBUG_PACKAGES`) se resuelven contra la
versión vieja del estándar y `make package` falla con:

    Error: Dependency = doesn't match FULLPKGNAME: <versión-vieja>

El comentario de `distribucion.sh` lo resume: los retroportados «deben
estar en `arboldes/usr/ports/mystuff` y en `/usr/ports` de current».

**Ejemplo (7.9)**: `lang/ruby` se subió de 4.0.2p1 (rama 7.9) a 4.0.7
(current). Solo actualizar `mystuff/lang/ruby/4.0` a 4.0.7 hizo que
`debug-ruby-4.0.7` fallara al empaquetar, porque su dependencia
`lang/ruby/4.0,-main` se resolvía contra `/usr/ports/lang/ruby/4.0`
(4.0.2p1). La solución fue alinear también el estándar:

```
doas sh -c 'cd /usr/ports/lang/ruby && cvs -q up -A -dP'
```

Después, `diff -r` entre `mystuff/lang/ruby` y `/usr/ports/lang/ruby`
muestra únicamente las diferencias propias de adJ (ver patrón 5).

---

## 9. Preservar comportamiento original de RubyGems en `mystuff`

**Patrón**: el porte estándar de Ruby trae
`patches/patch-lib_rubygems_rb`, que deshabilita `gem update --system`
con un mensaje («Ruby was installed using an OpenBSD package...»). En adJ
se quiere conservar el comportamiento original de RubyGems, es decir que
`doas gem update --system` siga disponible. Por eso, al sincronizar
`mystuff/lang/ruby` con el estándar, ese patch debe **excluirse** (no
copiarlo), y no debe agregarse el `REVISION` asociado.

**Ejemplo (7.9)**: al crear `mystuff/lang/ruby/4.0` en 4.0.7, la única
diferencia contra `/usr/ports/lang/ruby/4.0` es la ausencia de
`patches/patch-lib_rubygems_rb`.

---

## 10. Porte nuevo en C++20 con CMake y dependencias header-only

**Patrón**: para portar software C++20 (como `solc`, el compilador de
Solidity), se usa `MODULES = devel/cmake` y `COMPILER = base-clang
ports-gcc` con `COMPILER_LANGS = c++`. Las dependencias header-only
(`range-v3`, `nlohmann-json`) que usan `NO_BUILD = Yes` y `PKG_ARCH = *`
no se pueden instalar como dependencia automática de `make` (falla con
`don't know how to make ... .tgz`); hay que instalarlas por separado
desde `PKG_PATH` con `pkg_add` antes de compilar.

**Ejemplo (7.9)**: `mystuff/lang/solidity` (`solc` 0.8.37). Dependencias:
`devel/boost`, `devel/fmt`, `textproc/nlohmann-json`, `devel/range-v3`.
Flags CMake: `-DTESTS=OFF -DIGNORE_VENDORED_DEPENDENCIES=ON
-DPEDANTIC=OFF`. `nlohmann-json` y `range-v3` se instalan con `pkg_add`
antes del `make`, porque son header-only y `make install` falla al
intentar empaquetarlas.

---

## 11. Condición de carrera (lost wakeup) en tests de regresión

**Patrón**: al modificar un test de regresión que sincroniza hilos con
`pthread_cond_signal`/`pthread_cond_timedwait`, si se reduce el trabajo
del hilo principal puede aparecer un timeout (`pthread_cond_timedwait:
Operation timed out`) por *lost wakeup*: el hilo principal señaliza antes
de que el otro entre a `timedwait`. La solución es hacer el
`pthread_mutex_trylock` **antes** del `pthread_cond_signal`, para que el
otro hilo no pueda avanzar hasta que el primero entre a `timedwait` (que
libera el mutex).

**Ejemplo (7.9)**: `regress/lib/libc/locale/uselocale/uselocale.c`. El
parche `04-xlocale-wchar.patch` comentó pruebas del hilo principal,
volviéndolo tan rápido que señalizaba antes de que el hilo hijo entrara a
`pthread_cond_timedwait`. Se reordenó `switch_thread` para bloquear el
mutex antes de señalizar.

---

## 12. Actualización de seguridad que añade un símbolo/enum en una dependencia

**Patrón**: al subir un paquete (p. ej. un runtime con JIT) a una versión
que corrige una falla de seguridad, su código puede referenciar un
símbolo, enum o constante nueva de una biblioteca de la que depende.
Compilar contra la biblioteca vieja falla con
`use of undeclared identifier '...'`. El mirror de la rama estable no trae
la biblioteca con el fix.

**Resolución**: actualizar primero la biblioteca base al mismo nivel del
fix (bump de versión menor: `GH_TAGNAME`/`VERSION` + `make makesum` +
`make install`), y luego recompilar el paquete.

**Ejemplo (7.9)**: `node` 22.23.4 (CVE-2026-111497) referencia
`BROTLI_DECODER_ERROR_FORMAT_BLOCK_SWITCH`, que solo existe en
`brotli` ≥ 1.2.1. Se subió `brotli` de 1.2.0 a 1.2.1 y node compiló.

---

## 13. Flavor específico de un paquete en `distribucion.sh`

**Patrón**: `paquete <nombre>` compila el flavor por defecto. Si la
distribución usa un flavor específico (p. ej. `gtk3`), la línea debe ser
`FLAVOR=<flavor> paquete <nombre>`; la variable de entorno `FLAVOR` se
hereda en los `make` internos de la función y produce
`<nombre>-<versión>-<flavor>.tgz`.

**Ejemplo (7.9)**: `vim` (`FLAVORS=gtk3 lua perl python3 ruby`). Con
`paquete vim` salía `vim-9.2.1125.tgz` (sin gtk3); con
`FLAVOR=gtk3 paquete vim` sale `vim-9.2.1125-gtk3.tgz`.

---

## 14. Lock obsoleto en `<pobj>/locks`

**Patrón**: si un build se detiene con `kill -9` (SIGKILL), el lock del
porte queda en `<pobj>/locks/<port>-<versión>.lock`. El siguiente build se
queda en `Awaiting lock ...` sin avanzar.

**Resolución**: borrar el lock obsoleto (`doas rm -f
/usr/ports/pobj/locks/<port>-*.lock`).

**Ejemplo (7.9)**: `node-22.23.4v0.lock`.

---

## 15. Paquetes JIT requieren `wxallowed`

**Patrón**: los paquetes con JIT (node, firefox-esr, etc.) exigen que el
directorio de objetos (`WRKOBJDIR`/`pobj`) esté en un filesystem montado
con `wxallowed`. Si `pobj` es un symlink a NFS sin `wxallowed`, `make`
falla con `must be on a wxallowed filesystem`.

**Resolución**: montar el filesystem con `wxallowed` (p. ej.
`mount -u -o ...,wxallowed <mountpoint>`) y dejarlo en `/etc/fstab`.

**Ejemplo (7.9)**: `/usr/ports/pobj -> /var/www/adJ-ia/pobj` (NFS). Se
remontó el NFS con `wxallowed` para compilar node/firefox.

---

## 16. Mirror local con índice desactualizado

**Patrón**: un mirror local puede listar un paquete en su índice pero
fallar al descargar el `.tgz` (`404 Not Found`), porque el sync quedó
incompleto. No hay que compilarlo; basta bajarlo del mirror oficial.

**Resolución**: descargar el `.tgz` del mirror oficial (p. ej.
`cdn.openbsd.org`), firmarlo con la llave de adJ (`pkg_sign`) y copiarlo
a la distribución; y sincronizar el mirror local.

**Ejemplo (7.9)**: `libggml-0.9.11.tgz` da 404 en el mirror local
(`192.168.177.29`); se descargó de `cdn.openbsd.org`.

---

## 17. `make package` es no-op por la "cookie" del paquete

**Patrón**: `make package` (y `make build`/`make fake`) no hacen nada si el
`.tgz` ya existe en el repositorio de paquetes
(`/usr/ports/packages/<arq>/all/`). El paquete existente actúa como
"cookie" y marca el objetivo como cumplido, aunque la fuente y el fake
sean más nuevos. `make -n package` muestra el flujo, pero el `make` real
no ejecuta nada.

**Resolución**: borrar el paquete anterior (la cookie) antes de
re-empaquetar: `doas rm -f /usr/ports/packages/amd64/all/<pkg>-*.tgz`.

**Ejemplo (7.9)**: `bibletime-3.0.3.tgz` ya existía de una compilación
anterior, y `make package` no re-empaquetaba con los cambios.

---

## 18. Distfile ausente detiene el build sin aviso claro

**Patrón**: si el distfile falta en `/usr/ports/distfiles/`, `make
package` no avanza y no da error explícito (parece "no-op"). El paso a
paso `make extract` sí reporta el avance y es la forma de diagnosticar.

**Resolución**: descargar el distfile (p. ej. de GitHub con
`.../archive/refs/tags/<tag>.tar.gz`), verificar el `SHA256` contra
`distinfo` (`cksum -a sha256 -b`) y colocarlo en `/usr/ports/distfiles/`.

**Ejemplo (7.9)**: `bibletime-3.0.3.tar.gz` (GitHub, tag `v3.0.3`).

---

## 19. `change in plist` y el plist de referencia

**Patrón**: al empaquetar, la infraestructura compara el PLIST generado
(del fake) contra el de referencia en `/usr/ports/plist/<arq>/<pkg>`. Si
difieren (p. ej. porque se añadió un directorio), `make package` falla
con `Error: change in plist` y un diff `--- <pkg> +++ <pkg>-new`.

**Resolución**: `doas make plist` para regenerar `pkg/PLIST` desde el fake
(esto además quita entradas redundantes, p. ej. el directorio padre).
Luego actualizar la referencia:
`doas cp /usr/ports/plist/amd64/<pkg>-new /usr/ports/plist/amd64/<pkg>`,
y volver a `make package`.

**Ejemplo (7.9)**: `bibletime`; el `pkg/PLIST` tenía `share/doc/` (padre
redundante) y la referencia no traía `share/doc/bibletime/`.

---

## 20. No empaquetar a mano con `pkg_create`; directorios vacíos en el PLIST

**Patrón**: crear el paquete a mano con `pkg_create` omite las definiciones
`@tag` que inyecta la infraestructura (p. ej. `gtk-update-icon-cache`,
`update-desktop-database`); el paquete resultante no se instala
(`Error: @tag ... definition not found`). Además, un directorio vacío se
lista en el PLIST con barra final (`share/doc/bibletime/`), pero NO el
padre (`share/doc/`), que se crea solo al instalar.

**Resolución**: usar siempre `make package` (que arma los argumentos
completos de `pkg_create`), no `pkg_create` a mano. Para un directorio
vacío, listarlo con barra final y dejar que `make plist` ajuste el resto.

**Ejemplo (7.9)**: `bibletime` requiere `share/doc/bibletime/` vacío (si
no, aborta en `initDirectoryCache()` al no hallar la documentación).

---

## 21. Portes de documentación (basico/usuario/servidor_adJ)

**Patrón**: los tres manuales comparten `Make.inc` (`V=<versión>`). Para
subir versión: cambiar `V`, descargar de GitLab
`https://gitlab.com/pasosdeJesus/<pkg>/-/archive/<pkg>-<V>/<pkg>-<pkg>-<V>.tar.gz`,
calcular `cksum -a sha256 -b` (base64) y el tamaño (`wc -c`), actualizar
`distinfo` y colocar el `.tgz` en `/usr/ports/distfiles/`. El tarball
descomprime en `<pkg>-<pkg>-<V>` (la regla `post-extract` lo renombra).

**Ejemplo (7.9)**: `basico_adJ`, `usuario_adJ`, `servidor_adJ` subidos a
7.9.

---

## 22. Seguridad de OpenBSD en `packages-stable`

**Patrón**: las actualizaciones de seguridad (branch -stable) están en
`packages-stable/<arq>/`, no en `packages/<arq>/` (release). Si el mirror
local no las tiene, bajan de `cdn.openbsd.org`/`ftp.openbsd.org` y se
firman con `pkg_sign` para la distribución.

**Ejemplo (7.9)**: `firefox-esr-140.17.0` está en `packages-stable`, no en
`packages` (que trae 140.10.0).

---

## 23. Qt Quick: `QML_DISABLE_DISTANCEFIELD`

**Patrón**: en Qt Quick, el cache de glifos por "distance field" falla en
OpenBSD para varias fuentes TTF/OTF (los glifos se dibujan con el mismo
color/alfa que el fondo, invisibles; el subrayado sí se ve). Se corrige
con `qputenv("QML_DISABLE_DISTANCEFIELD", "1")` antes de crear la
`QApplication`.

**Ejemplo (7.9)**: `bibletime` (parche `patch-src_frontend_main_cpp`); sin
el parche, `QML_DISABLE_DISTANCEFIELD=1 bibletime` es el workaround.

---

## 24. Porte npm con `node_modules` empaquetado (JS puro)

**Patrón**: para un paquete npm JS puro (sin binarios nativos) se arma un
distfile con el tarball de `npm pack` + `node_modules` (instalado con
`npm install --omit=dev --ignore-scripts`), se copia todo a
`${PREFIX}/lib/node_modules/<nombre>/` y se hace symlink del binario con
`${TRUEPREFIX}`. Claves:

- `COMMENT` debe tener **60 caracteres como máximo** (`pkg_create` aborta
  con "comment is too long").
- `DESCR` debe ser **ASCII puro**: el em dash `—` (U+2014) provoca
  "DESCR contains weird characters"; usar `:` o `-`.
- Antes de empaquetar, **borrar los `man/` de `node_modules`**: `update-plist`
  marca `man/man1/*.1` como `@man` aunque estén bajo `lib/node_modules/...`
  (p. ej. la copia anidada de un *peer dependency*), y `pkg_add` sugiere
  agregar esa ruta a `/etc/man.conf`. La página real va en
  `${PREFIX}/man/man1/`.
- Los *peerDependencies* (npm >= 7) se instalan solos y quedan anidados
  (p. ej. `@pasosdejesus/m` dentro de `node_modules/@pasosdejesus/m` por
  `contract-test`); no hay que podarlos, se necesitan para resolver imports.
- Generar el PLIST con `make plist` (no a mano), `NO_BUILD=Yes`,
  `RUN_DEPENDS=lang/node`, `WRKDIST=${WRKDIR}/package` (root de `npm pack`).

**Ejemplo (7.9)**: `mystuff/devel/m` (`@pasosdejesus/m` 0.37.4), con
`@pasosdejesus/contract-test` y `@pasosdejesus/edr` como opcionales
empaquetadas.

---

## 25. Logo de xenodm: regenerar desde el SVG, no editar píxeles

**Patrón**: el logo de login (`arboldd/etc/X11/xenodm/pixmaps/adJ_*.xpm`)
se regenera desde `arboldvd/medios/logov.svg`, que trae la versión como un
`<tspan>` de texto. Cambiar la versión y re-renderizar es más fiable que
editar píxeles a mano (antes se hacía con GIMP).

**Resolución**: `hdes/cambia-version-logo.sh <versión>` (desde la raíz del
repo) cambia la versión en el `<tspan>` con `perl` y renderiza a las 4
profundidades (`-colors 3/32/255/255`) a 256×185.

**Claves**:

- `convert foo.svg …` **aplana el canal alfa a blanco** (ImageMagick delega
  en inkscape). Para conservar el fondo transparente, renderizar primero con
  `rsvg-convert -w 256 -h 185` y luego `convert foo.png -colors N xpm:`.
- `-colors N` de ImageMagick **cuenta también el `None`**; para "None +
  rojo + blanco" (3 entradas) se usa `-colors 3`, no `-colors 2`.
- El fondo transparente queda como `c None` en el XPM.
- Ajustar el lienzo del SVG al contenido: `viewBox` con el bbox que da
  `inkscape --query-all`.

**Ejemplo (7.9)**: `logov.svg` traía la versión `5.8` y un lienzo Carta
(612×792pt); se ajustó el lienzo a 705×508, se puso `7.9` y se regeneraron
los XPM. El `logov.svg` actualizado también se copia a `<versión>-amd64/medios/`.

---

## 26. Actualizar el instalador (tminiroot) a una nueva versión de OpenBSD

**Patrón**: el instalador traducido vive en `tminiroot/`: `install.sub`
(crudo), `install-lang.sub` (plantilla con mensajes `$_sl*`) y
`install-es.sub`/`install-en.sub` (generados con `conv.sh`). Al subir de
versión hay que sincronizar con `/usr/src/distrib/`.

**Resolución**:

- Copiar el `install.sub` nuevo: `cp /usr/src/distrib/miniroot/install.sub install.sub`
  (y `install-amd64.md` desde `distrib/amd64/common/` si cambió).
- Aplicar el `git diff` del crudo a `install-lang.sub` (los mensajes van con
  variables `$_sl*`; la lógica se copia tal cual).
- Regenerar con `./conv.sh es` y `./conv.sh en`; borrar los temporales
  `install-*-sinacentos` que deja `conv.sh`.

**Ejemplo (7.9)**: `install.sub` pasó de `1.1278` a `1.1286`: `[a-p]` →
`[${PARTITIONS}]`, IPv6 por defecto `none`→`autoconf`, `libLLVM.so.[0-8]`,
refactor de `munge_fstab`/`pick_keydisk` y la variable `PARTITIONS=a-p`
(con `a-zA-Z` si `kern.maxpartitions=52`). También se eliminaron dos líneas
obsoletas de `soii.key` (el sysctl `net.inet6.ip6.soiikey` no existe; la
clave RFC 7217 es el archivo `/etc/soii.key` que lee `slaacd`).

---

## 27. Regenerar `bsd.rd`

**Patrón**: `bsd.rd` (kernel instalador) se regenera con `autoBsdrd=s` en
`ver-local.sh` y `doas ./distribucion.sh`. No hace falta recompilar todo:
con los `auto*` previos en `n` solo corre ese bloque.

**Resolución**: el bloque `autoBsdrd` (`distribucion.sh:613-654`) enlaza
`tminiroot/install-es.sub` → `/usr/src/distrib/miniroot/install-es.sub`,
compila `cdbr` y `ramdisk_cd` con `DLENG=es`, y copia `obj/bsd.rd` a
`/releasedir` y a `<versión>-amd64/`. Requiere `/usr/src/distrib`,
`/sys/arch/amd64/stand/cdbr` y el `DESTDIR` poblado.

**Ejemplo (7.9)**: tras actualizar `tminiroot/` se regeneró `bsd.rd`
(11 315 152 bytes) y `eficdboot` en `7.9b1-amd64/`.

---

## 28. Porte `m` con tarball `-full` generado por CI (sin mpdj)

**Patrón**: el porte `mystuff/devel/m` se reestructuró para no depender de un
`node_modules` preinstalado a mano ni de red durante la compilación. La CI de
`m` genera un tarball `-full` (dist + man + node_modules de producción) y lo
publica en el Generic Package Registry de GitLab; el porte lo baja como
`DISTFILE` único con `NO_BUILD`. La extensión `mpdj` (PdJ) va aparte y NO se
incluye en el porte genérico.

**Resolución**:

- La CI (`scripts/build-full.sh` + job `publish-full` en `.gitlab-ci.yml`)
  compila `packages/m`, hace `pnpm pack` (que convierte `workspace:^` a rango
  semver, a diferencia de `npm pack`), borra `devDependencies`/
  `optionalPeerDependencies`/`peerDependencies`, instala con
  `pnpm install --prod --ignore-scripts --node-linker=hoisted` y genera
  `m-<V>-full.tar.gz`; luego lo sube al Generic Package Registry:
  `https://gitlab.com/api/v4/projects/76261690/packages/generic/m-full/<V>/...`.
- `--node-linker=hoisted` deja un `node_modules` plano y autocontenido (el
  layout por defecto usa enlaces simbólicos al store global, que se rompen al
  empaquetar).
- El porte: `DISTFILES = m-<V>-full.tar.gz`, `NO_BUILD = Yes`,
  `RUN_DEPENDS = lang/node`; `do-install` copia `dist`/`node_modules`/`man`.
- `pnpm pack` (no `npm pack`) desde `packages/m` es imprescindible: `npm pack`
  mantiene `workspace:^` y luego `pnpm install` no resuelve `contract-test`/`edr`.

**Trampa de `make package`**: el archivo `.tgz` ES la cookie del paquete y no
tiene prerequisitos; si ya existe (aunque sea viejo) `make package` no hace
nada. Para reconstruir: `rm /usr/ports/packages/amd64/all/m-*.tgz` (o
`make clean`) antes de `make package`.

**Ejemplo (7.9)**: `m-0.37.12-full.tar.gz` (14 MB) generado por
`scripts/build-full.sh` y empaquetado sin `mpdj`. Verificación de
`m/doc/packaging.md`: `m --version` 0.37.12, `m contract:compile` (solc nativo
0.8.37), `man m` y el pkg-readme; `ai:framework` (mpdj) ya NO está.

## 29. Archivos grandes: escribirlos fuera del disco raíz

**Patrón**: el disco raíz de una máquina de construcción (y por tanto `/tmp`,
`/home`, `/usr/src`) es pequeño frente a lo que consume la obra: los objetos
de ports (`/build/pobj`) rondan los 8 GB y los sets de instalación otros 5.
Un solo `virtual.raw` de QEMU (30 GB) o una imagen `.img` (6 GB) agotan el
espacio y rompen los builds con `No space left on device` sin mensaje claro
(el log del script queda vacío).

**Detección**: `df -h /` al 100% con pocos MB libres; `du -xsh /var/www/*`
para confirmar qué ocupa el disco local; `write` creativo falla aunque el
archivo destino esté en un filesystem grande (el *temporal* va a `/`).

**Resolución**: escribir todo artefacto grande (imágenes ISO/IMG/RAW, árboles
de scratch, tarballs extraídos, logs de compilación) en el filesystem grande
que comparte la VM con su anfitrión. En scripts, exponer una variable con
valor por omisión, como en `hdes/creaimg.sh`:

```sh
DIRIMG="${1:-${DIRIMG:-/var/www/adJ-ia/adJ}}"
```

Pasar esa ruta también al `make` del instalador
(`RELDIR=$RELDIR RELXDIR=$RELXDIR make`), porque `/usr/src/distrib/amd64/iso`
tiene rutas fijas por omisión en `/home/rel-*`.

La ruta concreta, el tamaño de los discos y la topología NFS de la VM de
desarrollo con IA están en
[aprendizajes-entorno-vm.md](aprendizajes-entorno-vm.md).

**Ejemplo (7.9p1)**: `hdes/qemu-autoinstall.js` escribía `virtual.raw` y la ISO
serial en `/tmp`; se movieron al repositorio. `hdes/creaimg.sh` construía en
`/home/rel-amd64` y dejaba la `.img` en el directorio actual; ahora ambos van a
`DIRIMG`.

## 30. `inst-adJ.sh` acumula referencias a paquetes y servicios desaparecidos

**Patrón**: el instalador conserva nombres de versiones viejas. Al ejecutarlo en
una versión nueva aparecen errores cosméticos que esconden fallas reales entre
el ruido: `rcctl: service php56_fpm does not exist`,
`ls: .../paquetes/t1lib*: No such file or directory`,
`cp: /root/xorg.conf.pordefecto: No such file or directory`.

**Detección**: ejecutar el instalador completo y filtrar el log:

```sh
tr -d '\000' < log | sed 's/\x1b\[[0-9;]*[A-Za-z]//g' | tr -d '\r' \
  | grep -aE 'does not exist|No such file|command not found'
```

**Resolución**:

- Servicio de PHP: el nombre sigue al paquete (`php-8.5.12` → `php85_fpm`,
  antes `php56_fpm`). Actualizarlo en **todas** las apariciones
  (`rcctl stop/disable`, `activarcs`, `/etc/rc.d/...`).
- `activarcs`: verificar `test -x /etc/rc.d/$ns` antes de `rcctl -q enable`, y
  registrar en la bitácora cuando el servicio no existe.
- Listas de `ls $PKG_PATH/paquete-*`: quitar los paquetes que ya no existen en
  la distribución (`t1lib`, `esound`, `atk`, `libaudiofile`).
- `insacp` debe seguir deteniéndose con `read` cuando falta un paquete: es el
  recordatorio de que la lista de paquetes quedó desactualizada.

**Ejemplo (7.9p1)**: seis correcciones en
`arboldd/usr/local/adJ/inst-adJ.sh`; verificación con `sh -n` y una ejecución
completa sobre una VM ya en 7.9p1.

## 31. `site79.tgz` se regenera con `distribucion.sh`, no a mano

**Patrón**: `site79.tgz` no contiene sólo `arboldd/`: también lleva lo listado
en `lista-site` (`usr/bin/colldef`, `usr/localedef`, cabeceras de locale y
cientos de archivos de `/usr/share/locale`, además de directorios vacíos como
`usr/share/zoneinfo/posix/...`).

**Resolución**: dejar que lo genere `distribucion.sh` (variable `autoSite=s`).
Reproducirlo a mano es frágil: las entradas de `lista-site` empiezan con `./` y
el script las copia con `cp -f /$i` (esto es `/./usr/bin/...`), lo que solo
funciona por la rama `test -d "/$D_DESTDIR/$i"` cuando `DESTDIR` está definido.
Una reconstrucción manual pierde directorios vacíos y puede arrastrar archivos
de builds anteriores.

**Verificación**: comparar el `inst-adJ.sh` embebido con el del repo:

```sh
tar -xzOf 7.9p1-amd64/site79.tgz ./usr/local/adJ/inst-adJ.sh \
  | diff - arboldd/usr/local/adJ/inst-adJ.sh
```

## 32. Firmar la distribución después de cada cambio en un juego

**Patrón**: `signify -C` valida la firma de `SHA256.sig` pero reporta `FAIL`
por archivo cuando un juego se regeneró después de firmar. Es fácil publicar así
porque `signify -C` imprime `Signature Verified` y los `FAIL` pasan
desapercibidos entre las 16 líneas.

**Resolución**: rehacer `SHA256`, firmarlo y regenerar `index.txt` cada vez que
cambie cualquier `*.tgz`/`bsd*`:

```sh
cd 7.9p1-amd64
rm -f SHA256 SHA256.sig
cksum -a sha256 $(ls *tgz INSTALL.amd64 bsd* cd* BUILDINFO) > SHA256
doas signify -S -e -s /etc/signify/adJ-79-base.sec -x SHA256.sig -m SHA256
doas signify -C -p /etc/signify/adJ-79-base.pub -x SHA256.sig   # 16 OK
ls -l | grep -v index.txt > index.txt
```

**Ejemplo (7.9p1)**: tras el `rsync` del X recompilado y del `site79.tgz`
nuevo, `xbase`, `xfont`, `xserv`, `xshare` y `site` daban `FAIL`; refirmar los
dejó en OK.

## 33. Codificación de los scripts: convertir latin1 → UTF-8

**Patrón**: varios scripts históricos están en ISO-8859-1 (un `ú` se ve como
`0xFA`). Las herramientas modernas los rechazan (`File content is not valid
UTF-8`) y las comparaciones con `grep`/`iconv` fallan sin explicación.

**Detección**:

```sh
git ls-files | while read f; do
  [ -f "$f" ] && ! iconv -f UTF-8 -t UTF-8 "$f" >/dev/null 2>&1 && echo "$f"
done
```

**Resolución**: `iconv -f ISO-8859-1 -t UTF-8` y verificar que el contenido no
cambió salvo la codificación:

```sh
diff <(iconv -f ISO-8859-1 -t UTF-8 archivo.latin1) archivo && echo identico
```

Probar después con `sh -n` los scripts y regenerar la ISO si se tocó
`tminiroot/install-en` (lo usa el instalador). No convertir binarios (`*.png`,
`*.ogg`, `*.oxt`, `*.tar.gz`).

**Ejemplo (7.9p1)**: `hdes/creaimg.sh`, `hdes/creaiso.sh`,
`hdes/servicio-kernel.sh`, `hdes/verificadep.sh`, `hdes/xenocaraadJ.sh`,
`arboldd/.../varcorreo.sh`, `tminiroot/install-en`,
`arboldvd/medios/terminos.txt` y el `MESSAGE` de `education/asigna`.

> Mantener este documento al día: detección, resolución y ejemplo.

## 34. Los `*-orig` conservan los permisos del tarball y el CVS corre como root

Los árboles `/usr/src$VP-orig`, `/usr/xenocara$VP-orig` y `/usr/ports$VP-orig`
son la **copia de referencia** y deben quedar **exactamente como vienen en**
`src.tar.gz`, `sys.tar.gz`, `xenocara.tar.gz` y `ports.tar.gz` del FTP. Los
tarballs guardan **uid/gid numéricos** (no `root:wheel`): `src.tar.gz` trae
`123:wheel` en la mayoría de archivos y `0:wheel` en algunos; `ports.tar.gz`
y `xenocara.tar.gz` traen `0:wheel`. Deben conservarse tal cual, igual que
`CVS/Root` = `/cvs` y `CVS/Tag` = `TOPENBSD_8_0`. No se reescriben los
`CVS/Root` a mano ni se hace `chown` recursivo al usuario.

**Procedimiento**:

```sh
# 1. Extraer COMO ROOT y CON -p, que conserva uid/gid del tarball.
#    Ojo: la p va ANTES de la f (tar -xpvzf, no -xvzfp).
cd /var/www/adJ-ia
doas mkdir -p src80-orig xenocara80-orig ports80-orig
doas tar -xpvzf fuentes80/src.tar.gz     -C src80-orig
doas tar -xpvzf fuentes80/sys.tar.gz     -C src80-orig     # el kernel sobre src
doas tar -xpvzf fuentes80/xenocara.tar.gz -C xenocara80-orig
doas tar -xpvzf fuentes80/ports.tar.gz    -C ports80-orig

# 2. ports.tar.gz anida todo bajo ports/: aplanar conservando dueños
doas sh -c 'cd ports80-orig && cp -Rp ports/. . && rm -rf ports'

# 3. Actualizar con CVS COMO ROOT (doas) y con -d explícito, porque el
#    CVS/Root original es /cvs y root no tiene CVSROOT en el entorno
doas sh -c 'cd src80-orig && cvs -z3 -d anoncvs@anoncvs4.usa.openbsd.org:/cvs \
  update -dAPd -rOPENBSD_8_0'
# ídem en xenocara80-orig y ports80-orig
```

**Por qué `-p`**: sin `-p`, `tar` como root aplica el umask y mapea uid/gid
por nombre en vez de por número. Con `-p` se conservan los números del archivo.

**Por qué root**: `cvs update` necesita escribir en cada directorio y en los
`CVS/Entries`. Si el árbol pertenece a `root`, el update falla con
"Permission denied" y el árbol queda a medias. Corriendo con `doas` no hay ese
problema y los permisos permanecen los del tarball.

**El árbol de trabajo sí se normaliza**: `/usr/src`, `/usr/xenocara` y
`/usr/ports` son copias de trabajo y sí pasan a `vtamara:wsrc`:

```sh
doas rsync -ravzp --delete /usr/src80-orig/* /usr/src/
doas chown -R vtamara:wsrc /usr/src /usr/xenocara /usr/ports
```

**Verificación**:

```sh
doas cat src80-orig/CVS/Root      # /cvs
doas cat src80-orig/CVS/Tag       # TOPENBSD_8_0
doas ls -ln src80-orig | head -3  # uid/gid numéricos del tarball
doas grep '#define OpenBSD8_0' /usr/src/sys/sys/param.h
```

**Síntoma del error**: `rsync: [receiver] mkstemp "/usr/src/sys/.../.archivo.XXXX" failed: Permission denied (13)`
durante la etapa de CVS de `distribucion.sh`, o `cvs update: No CVSROOT
specified!` si el `CVS/Root` apunta a un repositorio local inexistente.

## 35. `rc.d` de adJ: variables `servicio`, no `daemon`

**Patrón**: en adJ los servicios se llaman "servicio" y sus `rc.d` propios
usan `servicio`/`servicio_flags`. `/etc/rc.d/rc.subr` de adJ acepta ambas
familias (convierte `daemon` → `servicio`), así que lo que escriba adJ debe
usar `servicio`. Sin embargo, los `rc.d` que vienen de OpenBSD 8.0 usan
`daemon`/`daemon_flags`, y algunos scripts parcheados quedan **mezclados**:
declaran `servicio=` pero expanden `$daemon-checkconf` (o al revés).

**Síntoma**: `rcctl check unbound` responde `unbound(failed)` y el arranque
imprime, por ejemplo, `/etc/rc.d/unbound: -checkconf: not found`, porque
`$daemon` está vacío y el comando queda como `-checkconf`. `rcctl log` no
explica nada. `ksh -x /etc/rc.d/<s> check` muestra la expansión.

**Dónde se hace la conversión**: en la construcción, no en `inst-adJ.sh`.
`distribucion.sh` ejecuta `arboldd/usr/local/adJ/servicio-etc.sh` sobre
`/etc` y `/usr/src/etc`; su sección "Archivos de etc/rc.d" cambia ahí
`daemon=`/`daemon_flags=` por `servicio=`/`servicio_flags=` **y el uso**
`$daemon` → `$servicio` (además de `{daemon}` y `$service*`). Las plantillas
que escribe adJ (`inst-adJ.sh` para `rc.d/montaje`, `crea-vnds.sh`) ya usan
`servicio` desde el principio (`#!/bin/ksh`).

**Resolución**:

- Plantillas propias: `servicio="/sbin/mount"`, nunca `daemon=`.
- Un `rc.d` que ya está en la máquina con la mezcla (`servicio=` declarado y
  `$daemon-*` en el cuerpo) se corrige en el momento con
  `sed -i '' -e 's/$daemon-/$servicio-/g'`; `inst-adJ.sh` sólo avisa con el
  comando exacto, no parchea a ciegas.
- Scripts con la mezcla: en adJ se prefiere cambiar `$daemon-*` por
  `$servicio-*` (no agregar `daemon=`). En `unbound`:
  `sed -i '' -e 's/$daemon-/$servicio-/g' /etc/rc.d/unbound`, que deja
  `$servicio-checkconf` y `$servicio-anchor` junto a la declaración
  `servicio=` que ya tenía.
- `sed` de BSD concatena con la línea siguiente si el texto de `a` no lleva
  una línea vacía: usar `-e '/patron/a` + texto + línea en blanco + `'`.

**Detección**:

```sh
grep -l '[^a-z_]daemon=' /etc/rc.d/* 2>/dev/null | while read f; do
  grep -Fq '$daemon-' "$f" && ! grep -q '^daemon=' "$f" && echo "$f"
done
```

(El `$daemon-` va entre comillas simples: expandirlo no sirve de nada y
rompe el patrón.)

**Ejemplo (8.0b1)**: `/etc/rc.d/unbound` declaraba `servicio` y usaba
`$daemon-checkconf`; cambiando a `$servicio-checkconf` (y `$servicio-anchor`)
`rcctl restart unbound` arranca, sin agregar `daemon=`.
