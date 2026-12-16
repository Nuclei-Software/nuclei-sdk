#!/bin/env bash

APPDIR=${1:-application}

SCRIPTDIR=$(dirname $(readlink -f $BASH_SOURCE))
SCRIPTDIR=$(readlink -f $SCRIPTDIR)
if [ "x$NSDK_ROOT" == "x"  ] ; then
    NSDK_ROOT=$(readlink -f $SCRIPTDIR/../../..)
fi

pushd $NSDK_ROOT/$APPDIR > /dev/null

totaladdibnecnt=0

echo "app,corecfg,xlczcnt,addibnecnt"
for ext in _xxlcz _zca_zcb_zcf_zcmp_zcmt_xxlcz ; do
    for appdir in `find . -name Makefile | xargs dirname`; do
        skipcases=("demo_dsp" "demo_vnice")
        for case in "${skipcases[@]}"; do
            if [[ "$appdir" == *"$case"* ]] ; then
                # see https://blog.csdn.net/focus_lyh/article/details/112319193
                continue 2
            fi
        done
        for core in n300 n300f nx900 nx900f ; do
            archext=$ext
            if [[ "$core" == *"x"* ]] || [[ ! "$core" == *"f"* ]] ; then
                archext=${archext/_zcf/}
            fi
            pushd $appdir > /dev/null
            make SILENT=1 clean > /dev/null
            buildout=$(make SILENT=1 CORE=$core ARCH_EXT=$archext -j dasm 2>&1)
            buildret=$?
            dasmfile=$(printf '%s\n' "$buildout" | sed -n 's/^Generated: //p' | tr ' ' '\n' | grep '\.dasm$' | head -n 1)
            if [ $buildret -ne 0 ] || [ -z "$dasmfile" ] || [ ! -f "$dasmfile" ] ; then
                errmsg=$(printf '%s\n' "$buildout" | grep 'ld: cannot find -lnmsis')
                if [ -z "$errmsg" ] ; then
                    echo "ERROR: Unable to build $appdir for CORE=$core ARCH_EXT=$archext"
                    printf '%s\n' "$buildout" | grep "Error:"
                    popd > /dev/null
                    exit 1
                else
                    popd > /dev/null
                    continue
                fi
            else
                xlczinscnt=$(grep -e "xl\." "$dasmfile" | wc -l)
                addibnecnt=$(grep -e "xl\.addibne" "$dasmfile" | wc -l)
            fi
            totaladdibnecnt=$(($addibnecnt+$totaladdibnecnt))
            echo "$appdir,$core$archext,$xlczinscnt,$addibnecnt"
            popd > /dev/null
        done
    done
done

popd > /dev/null

if [[ $totaladdibnecnt -ge 0 ]] ; then
    echo "Generate totally $totaladdibnecnt xl.addibne instructions"
    exit 0
fi

echo "ERORR: No xl.addibne generated!"
exit 1
