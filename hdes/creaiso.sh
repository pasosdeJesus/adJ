#!/bin/sh
# Crea imagen ISO
# Dominio público. vtamara@pasosdeJesus.org 2008
# http://bsd.b3ta.org/2007/11/06/custom-openbsd-42-bootable-cd/

. ./ver.sh

if (test ! -d $V$VESP-$ARQ) then {
	echo "No existe el directorio $V$VESP-$ARQ";
	exit 1;
} fi;
if (test -f $V$VESP-$ARQ/cdemu$VP.iso) then {
	# crear cdrom42.fs 
	cmd="./hdes/geteltorito.pl $V$VESP-$ARQ/cdemu$VP.iso  > $V$VESP-$ARQ/cdrom$VP.fs"
	echo "$cmd"
	eval "$cmd"
	im=cdrom$VP.fs;
}
else {
	im=floppy$VP.fs
} fi;

im=cdbr

cd $V$VESP-$ARQ
# doas expone DOAS_USER (root); el grupo buscado debe ser el primario del
# duenio, porque en OpenBSD/adJ el de root es wheel y no "root".
duenio="${DOAS_USER:-${SUDO_USER:-$USER}}"
grupo=$(id -gn "$duenio" 2>/dev/null || echo wheel)
[ "$duenio" = "root" ] && grupo=wheel

# cdboot de OpenBSD/adJ busca el kernel de instalacion en /$V/$ARQ/bsd.rd,
# pero los juegos y utilidades de adJ van en la raiz del CD (layout de 7.9).
# Se arma un arbol temporal con la raiz del CD mas ese subdirectorio; los
# archivos no se copian, se enlazan, y los binarios de arranque van directo.
arbol=../$V$VESP-$ARQ-cd
rm -rf "$arbol"
mkdir -p "$arbol/$V/$ARQ"
for i in *; do
  [ "$i" = "$V" ] && continue
  ln -s "../$i" "$arbol/$i"
done
cp bsd.rd "$arbol/$V/$ARQ/bsd.rd"
chmod 755 "$arbol/$V/$ARQ/bsd.rd"
cp cdboot cdbr "$arbol/$V/$ARQ/"
cp cdbr "$arbol/cdbr"
cp eficdboot "$arbol/eficdboot"
[ -f boot.catalog ] && cp boot.catalog "$arbol/boot.catalog"
[ -f Derechos.txt ] && cp Derechos.txt "$arbol/Derechos.txt"
doas chown -R "$duenio:$grupo" "$arbol"

cmd="mkhybrid -vv -r -e eficdboot -b cdbr -c boot.catalog -l -f -T -J -o ../AprendiendoDeJesus-$V$VESP-$ARQ.iso  $arbol"
echo "$cmd";
eval "$cmd";
rm -rf "$arbol"



