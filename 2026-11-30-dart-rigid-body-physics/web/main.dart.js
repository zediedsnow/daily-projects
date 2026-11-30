(function dartProgram(){function copyProperties(a,b){var s=Object.keys(a)
for(var r=0;r<s.length;r++){var q=s[r]
b[q]=a[q]}}function mixinPropertiesHard(a,b){var s=Object.keys(a)
for(var r=0;r<s.length;r++){var q=s[r]
if(!b.hasOwnProperty(q)){b[q]=a[q]}}}function mixinPropertiesEasy(a,b){Object.assign(b,a)}var z=function(){var s=function(){}
s.prototype={p:{}}
var r=new s()
if(!(Object.getPrototypeOf(r)&&Object.getPrototypeOf(r).p===s.prototype.p))return false
try{if(typeof navigator!="undefined"&&typeof navigator.userAgent=="string"&&navigator.userAgent.indexOf("Chrome/")>=0)return true
if(typeof version=="function"&&version.length==0){var q=version()
if(/^\d+\.\d+\.\d+\.\d+$/.test(q))return true}}catch(p){}return false}()
function inherit(a,b){a.prototype.constructor=a
a.prototype["$i"+a.name]=a
if(b!=null){if(z){Object.setPrototypeOf(a.prototype,b.prototype)
return}var s=Object.create(b.prototype)
copyProperties(a.prototype,s)
a.prototype=s}}function inheritMany(a,b){for(var s=0;s<b.length;s++){inherit(b[s],a)}}function mixinEasy(a,b){mixinPropertiesEasy(b.prototype,a.prototype)
a.prototype.constructor=a}function mixinHard(a,b){mixinPropertiesHard(b.prototype,a.prototype)
a.prototype.constructor=a}function lazy(a,b,c,d){var s=a
a[b]=s
a[c]=function(){if(a[b]===s){a[b]=d()}a[c]=function(){return this[b]}
return a[b]}}function lazyFinal(a,b,c,d){var s=a
a[b]=s
a[c]=function(){if(a[b]===s){var r=d()
if(a[b]!==s){A.kt(b)}a[b]=r}var q=a[b]
a[c]=function(){return q}
return q}}function makeConstList(a,b){if(b!=null)A.j(a,b)
a.$flags=7
return a}function convertToFastObject(a){function t(){}t.prototype=a
new t()
return a}function convertAllToFastObject(a){for(var s=0;s<a.length;++s){convertToFastObject(a[s])}}var y=0
function instanceTearOffGetter(a,b){var s=null
return a?function(c){if(s===null)s=A.eX(b)
return new s(c,this)}:function(){if(s===null)s=A.eX(b)
return new s(this,null)}}function staticTearOffGetter(a){var s=null
return function(){if(s===null)s=A.eX(a).prototype
return s}}var x=0
function tearOffParameters(a,b,c,d,e,f,g,h,i,j){if(typeof h=="number"){h+=x}return{co:a,iS:b,iI:c,rC:d,dV:e,cs:f,fs:g,fT:h,aI:i||0,nDA:j}}function installStaticTearOff(a,b,c,d,e,f,g,h){var s=tearOffParameters(a,true,false,c,d,e,f,g,h,false)
var r=staticTearOffGetter(s)
a[b]=r}function installInstanceTearOff(a,b,c,d,e,f,g,h,i,j){c=!!c
var s=tearOffParameters(a,false,c,d,e,f,g,h,i,!!j)
var r=instanceTearOffGetter(c,s)
a[b]=r}function setOrUpdateInterceptorsByTag(a){var s=v.interceptorsByTag
if(!s){v.interceptorsByTag=a
return}copyProperties(a,s)}function setOrUpdateLeafTags(a){var s=v.leafTags
if(!s){v.leafTags=a
return}copyProperties(a,s)}function updateTypes(a){var s=v.types
var r=s.length
s.push.apply(s,a)
return r}function updateHolder(a,b){copyProperties(b,a)
return a}var hunkHelpers=function(){var s=function(a,b,c,d,e){return function(f,g,h,i){return installInstanceTearOff(f,g,a,b,c,d,[h],i,e,false)}},r=function(a,b,c,d){return function(e,f,g,h){return installStaticTearOff(e,f,a,b,c,[g],h,d)}}
return{inherit:inherit,inheritMany:inheritMany,mixin:mixinEasy,mixinHard:mixinHard,installStaticTearOff:installStaticTearOff,installInstanceTearOff:installInstanceTearOff,_instance_0u:s(0,0,null,["$0"],0),_instance_1u:s(0,1,null,["$1"],0),_instance_2u:s(0,2,null,["$2"],0),_instance_0i:s(1,0,null,["$0"],0),_instance_1i:s(1,1,null,["$1"],0),_instance_2i:s(1,2,null,["$2"],0),_static_0:r(0,null,["$0"],0),_static_1:r(1,null,["$1"],0),_static_2:r(2,null,["$2"],0),makeConstList:makeConstList,lazy:lazy,lazyFinal:lazyFinal,updateHolder:updateHolder,convertToFastObject:convertToFastObject,updateTypes:updateTypes,setOrUpdateInterceptorsByTag:setOrUpdateInterceptorsByTag,setOrUpdateLeafTags:setOrUpdateLeafTags}}()
function initializeDeferredHunk(a){x=v.types.length
a(hunkHelpers,v,w,$)}var J={
f2(a,b,c,d){return{i:a,p:b,e:c,x:d}},
ec(a){var s,r,q,p,o,n=a[v.dispatchPropertyName]
if(n==null)if($.f_==null){A.ka()
n=a[v.dispatchPropertyName]}if(n!=null){s=n.p
if(!1===s)return n.i
if(!0===s)return a
r=Object.getPrototypeOf(a)
if(s===r)return n.i
if(n.e===r)throw A.h(A.fB("Return interceptor for "+A.o(s(a,n))))}q=a.constructor
if(q==null)p=null
else{o=$.dS
if(o==null)o=$.dS=v.getIsolateTag("_$dart_js")
p=q[o]}if(p!=null)return p
p=A.ke(a)
if(p!=null)return p
if(typeof a=="function")return B.M
s=Object.getPrototypeOf(a)
if(s==null)return B.y
if(s===Object.prototype)return B.y
if(typeof q=="function"){o=$.dS
if(o==null)o=$.dS=v.getIsolateTag("_$dart_js")
Object.defineProperty(q,o,{value:B.p,enumerable:false,writable:true,configurable:true})
return B.p}return B.p},
i6(a,b){if(a<0||a>4294967295)throw A.h(A.a4(a,0,4294967295,"length",null))
return J.i7(new Array(a),b)},
i7(a,b){var s=A.j(a,b.i("t<0>"))
s.$flags=1
return s},
aJ(a){if(typeof a=="number"){if(Math.floor(a)==a)return J.bs.prototype
return J.cu.prototype}if(typeof a=="string")return J.aS.prototype
if(a==null)return J.bt.prototype
if(typeof a=="boolean")return J.ct.prototype
if(Array.isArray(a))return J.t.prototype
if(typeof a!="object"){if(typeof a=="function")return J.aa.prototype
if(typeof a=="symbol")return J.aU.prototype
if(typeof a=="bigint")return J.aT.prototype
return a}if(a instanceof A.q)return a
return J.ec(a)},
eb(a){if(typeof a=="string")return J.aS.prototype
if(a==null)return a
if(Array.isArray(a))return J.t.prototype
if(typeof a!="object"){if(typeof a=="function")return J.aa.prototype
if(typeof a=="symbol")return J.aU.prototype
if(typeof a=="bigint")return J.aT.prototype
return a}if(a instanceof A.q)return a
return J.ec(a)},
hp(a){if(a==null)return a
if(Array.isArray(a))return J.t.prototype
if(typeof a!="object"){if(typeof a=="function")return J.aa.prototype
if(typeof a=="symbol")return J.aU.prototype
if(typeof a=="bigint")return J.aT.prototype
return a}if(a instanceof A.q)return a
return J.ec(a)},
d_(a){if(a==null)return a
if(typeof a!="object"){if(typeof a=="function")return J.aa.prototype
if(typeof a=="symbol")return J.aU.prototype
if(typeof a=="bigint")return J.aT.prototype
return a}if(a instanceof A.q)return a
return J.ec(a)},
aN(a,b){if(a==null)return b==null
if(typeof a!="object")return b!=null&&a===b
return J.aJ(a).J(a,b)},
hQ(a,b,c,d){return J.d_(a).bB(a,b,c,d)},
hR(a,b){return J.hp(a).U(a,b)},
ak(a){return J.aJ(a).gv(a)},
ev(a){return J.hp(a).gN(a)},
ca(a){return J.eb(a).gq(a)},
hS(a){return J.d_(a).gbf(a)},
fa(a){return J.d_(a).gbg(a)},
hT(a){return J.aJ(a).gO(a)},
hU(a){return J.d_(a).gbn(a)},
fb(a,b){return J.d_(a).scr(a,b)},
cb(a){return J.aJ(a).h(a)},
br:function br(){},
ct:function ct(){},
bt:function bt(){},
F:function F(){},
aq:function aq(){},
cz:function cz(){},
bL:function bL(){},
aa:function aa(){},
aT:function aT(){},
aU:function aU(){},
t:function t(a){this.$ti=a},
cs:function cs(){},
d6:function d6(a){this.$ti=a},
bk:function bk(a,b,c){var _=this
_.a=a
_.b=b
_.c=0
_.d=null
_.$ti=c},
bu:function bu(){},
bs:function bs(){},
cu:function cu(){},
aS:function aS(){}},A={ey:function ey(){},
fo(a){return new A.bw("Field '"+a+"' has been assigned during initialization.")},
m(a){return new A.bw("Field '"+a+"' has not been initialized.")},
ed(a){var s,r=a^48
if(r<=9)return r
s=a|32
if(97<=s&&s<=102)return s-87
return-1},
as(a,b){a=a+b&536870911
a=a+((a&524287)<<10)&536870911
return a^a>>>6},
eI(a){a=a+((a&67108863)<<3)&536870911
a^=a>>>11
return a+((a&16383)<<15)&536870911},
ip(a,b,c){return A.eI(A.as(A.as(c,a),b))},
hl(a,b,c){return a},
f0(a){var s,r
for(s=$.T.length,r=0;r<s;++r)if(a===$.T[r])return!0
return!1},
fm(){return new A.bJ("No element")},
bw:function bw(a){this.a=a},
ck:function ck(a){this.a=a},
di:function di(){},
bp:function bp(){},
V:function V(){},
ac:function ac(a,b,c){var _=this
_.a=a
_.b=b
_.c=0
_.d=null
_.$ti=c},
bA:function bA(a,b,c){this.a=a
this.b=b
this.$ti=c},
bN:function bN(a,b,c){this.a=a
this.b=b
this.$ti=c},
bO:function bO(a,b,c){this.a=a
this.b=b
this.$ti=c},
aR:function aR(){},
aD:function aD(){},
b0:function b0(){},
bF:function bF(a,b){this.a=a
this.$ti=b},
i1(){throw A.h(A.b2("Cannot modify unmodifiable Map"))},
hy(a){var s=v.mangledGlobalNames[a]
if(s!=null)return s
return"minified:"+a},
l6(a,b){var s
if(b!=null){s=b.x
if(s!=null)return s}return t.aU.b(a)},
o(a){var s
if(typeof a=="string")return a
if(typeof a=="number"){if(a!==0)return""+a}else if(!0===a)return"true"
else if(!1===a)return"false"
else if(a==null)return"null"
s=J.cb(a)
return s},
cA(a){var s,r=$.ft
if(r==null)r=$.ft=Symbol("identityHashCode")
s=a[r]
if(s==null){s=Math.random()*0x3fffffff|0
a[r]=s}return s},
eD(a,b){var s,r=/^\s*[+-]?((0x[a-f0-9]+)|(\d+)|([a-z0-9]+))\s*$/i.exec(a)
if(r==null)return null
if(3>=r.length)return A.a(r,3)
s=r[3]
if(s!=null)return parseInt(a,10)
if(r[2]!=null)return parseInt(a,16)
return null},
cB(a){var s,r,q,p
if(a instanceof A.q)return A.K(A.bi(a),null)
s=J.aJ(a)
if(s===B.L||s===B.N||t.ak.b(a)){r=B.r(a)
if(r!=="Object"&&r!=="")return r
q=a.constructor
if(typeof q=="function"){p=q.name
if(typeof p=="string"&&p!=="Object"&&p!=="")return p}}return A.K(A.bi(a),null)},
fu(a){var s,r,q
if(a==null||typeof a=="number"||A.eS(a))return J.cb(a)
if(typeof a=="string")return JSON.stringify(a)
if(a instanceof A.am)return a.h(0)
if(a instanceof A.aj)return a.b_(!0)
s=$.hO()
for(r=0;r<1;++r){q=s[r].ct(a)
if(q!=null)return q}return"Instance of '"+A.cB(a)+"'"},
id(){return Date.now()},
ig(){var s,r
if($.dg!==0)return
$.dg=1000
if(typeof window=="undefined")return
s=window
if(s==null)return
if(!!s.dartUseDateNowForTicks)return
r=s.performance
if(r==null)return
if(typeof r.now!="function")return
$.dg=1e6
$.eE=new A.df(r)},
ih(a,b,c){var s,r,q,p
if(c<=500&&b===0&&c===a.length)return String.fromCharCode.apply(null,a)
for(s=b,r="";s<c;s=q){q=s+500
p=q<c?q:c
r+=String.fromCharCode.apply(null,a.subarray(s,p))}return r},
aB(a){var s
if(0<=a){if(a<=65535)return String.fromCharCode(a)
if(a<=1114111){s=a-65536
return String.fromCharCode((B.d.ao(s,10)|55296)>>>0,s&1023|56320)}}throw A.h(A.a4(a,0,1114111,null,null))},
ie(a){var s=a.$thrownJsError
if(s==null)return null
return A.bh(s)},
k8(a){throw A.h(A.hj(a))},
a(a,b){if(a==null)J.ca(a)
throw A.h(A.e9(a,b))},
e9(a,b){var s,r="index"
if(!A.h9(b))return new A.a2(!0,b,r,null)
s=A.au(J.ca(a))
if(b<0||b>=s)return A.fl(b,s,a,r)
return new A.aY(null,null,!0,b,r,"Value not in range")},
hj(a){return new A.a2(!0,a,null,null)},
h(a){return A.x(a,new Error())},
x(a,b){var s
if(a==null)a=new A.af()
b.dartException=a
s=A.kv
if("defineProperty" in Object){Object.defineProperty(b,"message",{get:s})
b.name=""}else b.toString=s
return b},
kv(){return J.cb(this.dartException)},
l(a,b){throw A.x(a,b==null?new Error():b)},
aM(a,b,c){var s
if(b==null)b=0
if(c==null)c=0
s=Error()
A.l(A.jj(a,b,c),s)},
jj(a,b,c){var s,r,q,p,o,n,m,l,k
if(typeof b=="string")s=b
else{r="[]=;add;removeWhere;retainWhere;removeRange;setRange;setInt8;setInt16;setInt32;setUint8;setUint16;setUint32;setFloat32;setFloat64".split(";")
q=r.length
p=b
if(p>q){c=p/q|0
p%=q}s=r[p]}o=typeof c=="string"?c:"modify;remove from;add to".split(";")[c]
n=t.aH.b(a)?"list":"ByteData"
m=a.$flags|0
l="a "
if((m&4)!==0)k="constant "
else if((m&2)!==0){k="unmodifiable "
l="an "}else k=(m&1)!==0?"fixed-length ":""
return new A.bM("'"+s+"': Cannot "+o+" "+l+k+n)},
w(a){throw A.h(A.an(a))},
ag(a){var s,r,q,p,o,n
a=A.kh(a.replace(String({}),"$receiver$"))
s=a.match(/\\\$[a-zA-Z]+\\\$/g)
if(s==null)s=A.j([],t.s)
r=s.indexOf("\\$arguments\\$")
q=s.indexOf("\\$argumentsExpr\\$")
p=s.indexOf("\\$expr\\$")
o=s.indexOf("\\$method\\$")
n=s.indexOf("\\$receiver\\$")
return new A.dn(a.replace(new RegExp("\\\\\\$arguments\\\\\\$","g"),"((?:x|[^x])*)").replace(new RegExp("\\\\\\$argumentsExpr\\\\\\$","g"),"((?:x|[^x])*)").replace(new RegExp("\\\\\\$expr\\\\\\$","g"),"((?:x|[^x])*)").replace(new RegExp("\\\\\\$method\\\\\\$","g"),"((?:x|[^x])*)").replace(new RegExp("\\\\\\$receiver\\\\\\$","g"),"((?:x|[^x])*)"),r,q,p,o,n)},
dp(a){return function($expr$){var $argumentsExpr$="$arguments$"
try{$expr$.$method$($argumentsExpr$)}catch(s){return s.message}}(a)},
fA(a){return function($expr$){try{$expr$.$method$}catch(s){return s.message}}(a)},
ez(a,b){var s=b==null,r=s?null:b.method
return new A.cv(a,r,s?null:b.receiver)},
c9(a){if(a==null)return new A.db(a)
if(typeof a!=="object")return a
if("dartException" in a)return A.aL(a,a.dartException)
return A.jR(a)},
aL(a,b){if(t.U.b(b))if(b.$thrownJsError==null)b.$thrownJsError=a
return b},
jR(a){var s,r,q,p,o,n,m,l,k,j,i,h,g
if(!("message" in a))return a
s=a.message
if("number" in a&&typeof a.number=="number"){r=a.number
q=r&65535
if((B.d.ao(r,16)&8191)===10)switch(q){case 438:return A.aL(a,A.ez(A.o(s)+" (Error "+q+")",null))
case 445:case 5007:A.o(s)
return A.aL(a,new A.bE())}}if(a instanceof TypeError){p=$.hA()
o=$.hB()
n=$.hC()
m=$.hD()
l=$.hG()
k=$.hH()
j=$.hF()
$.hE()
i=$.hJ()
h=$.hI()
g=p.M(s)
if(g!=null)return A.aL(a,A.ez(A.bc(s),g))
else{g=o.M(s)
if(g!=null){g.method="call"
return A.aL(a,A.ez(A.bc(s),g))}else if(n.M(s)!=null||m.M(s)!=null||l.M(s)!=null||k.M(s)!=null||j.M(s)!=null||m.M(s)!=null||i.M(s)!=null||h.M(s)!=null){A.bc(s)
return A.aL(a,new A.bE())}}return A.aL(a,new A.cH(typeof s=="string"?s:""))}if(a instanceof RangeError){if(typeof s=="string"&&s.indexOf("call stack")!==-1)return new A.bI()
s=function(b){try{return String(b)}catch(f){}return null}(a)
return A.aL(a,new A.a2(!1,null,null,typeof s=="string"?s.replace(/^RangeError:\s*/,""):s))}if(typeof InternalError=="function"&&a instanceof InternalError)if(typeof s=="string"&&s==="too much recursion")return new A.bI()
return a},
bh(a){var s
if(a==null)return new A.bX(a)
s=a.$cachedTrace
if(s!=null)return s
s=new A.bX(a)
if(typeof a==="object")a.$cachedTrace=s
return s},
ht(a){if(a==null)return J.ak(a)
if(typeof a=="object")return A.cA(a)
return J.ak(a)},
k5(a,b){var s,r,q,p=a.length
for(s=0;s<p;s=q){r=s+1
q=r+1
b.u(0,a[s],a[r])}return b},
jt(a,b,c,d,e,f){t.Z.a(a)
switch(A.au(b)){case 0:return a.$0()
case 1:return a.$1(c)
case 2:return a.$2(c,d)
case 3:return a.$3(c,d,e)
case 4:return a.$4(c,d,e,f)}throw A.h(new A.dJ("Unsupported number of arguments for wrapped closure"))},
bg(a,b){var s
if(a==null)return null
s=a.$identity
if(!!s)return s
s=A.k0(a,b)
a.$identity=s
return s},
k0(a,b){var s
switch(b){case 0:s=a.$0
break
case 1:s=a.$1
break
case 2:s=a.$2
break
case 3:s=a.$3
break
case 4:s=a.$4
break
default:s=null}if(s!=null)return s.bind(a)
return function(c,d,e){return function(f,g,h,i){return e(c,d,f,g,h,i)}}(a,b,A.jt)},
i0(a2){var s,r,q,p,o,n,m,l,k,j,i=a2.co,h=a2.iS,g=a2.iI,f=a2.nDA,e=a2.aI,d=a2.fs,c=a2.cs,b=d[0],a=c[0],a0=i[b],a1=a2.fT
a1.toString
s=h?Object.create(new A.cE().constructor.prototype):Object.create(new A.aO(null,null).constructor.prototype)
s.$initialize=s.constructor
r=h?function static_tear_off(){this.$initialize()}:function tear_off(a3,a4){this.$initialize(a3,a4)}
s.constructor=r
r.prototype=s
s.$_name=b
s.$_target=a0
q=!h
if(q)p=A.fj(b,a0,g,f)
else{s.$static_name=b
p=a0}s.$S=A.hX(a1,h,g)
s[a]=p
for(o=p,n=1;n<d.length;++n){m=d[n]
if(typeof m=="string"){l=i[m]
k=m
m=l}else k=""
j=c[n]
if(j!=null){if(q)m=A.fj(k,m,g,f)
s[j]=m}if(n===e)o=m}s.$C=o
s.$R=a2.rC
s.$D=a2.dV
return r},
hX(a,b,c){if(typeof a=="number")return a
if(typeof a=="string"){if(b)throw A.h("Cannot compute signature for static tearoff.")
return function(d,e){return function(){return e(this,d)}}(a,A.hV)}throw A.h("Error in functionType of tearoff")},
hY(a,b,c,d){var s=A.fh
switch(b?-1:a){case 0:return function(e,f){return function(){return f(this)[e]()}}(c,s)
case 1:return function(e,f){return function(g){return f(this)[e](g)}}(c,s)
case 2:return function(e,f){return function(g,h){return f(this)[e](g,h)}}(c,s)
case 3:return function(e,f){return function(g,h,i){return f(this)[e](g,h,i)}}(c,s)
case 4:return function(e,f){return function(g,h,i,j){return f(this)[e](g,h,i,j)}}(c,s)
case 5:return function(e,f){return function(g,h,i,j,k){return f(this)[e](g,h,i,j,k)}}(c,s)
default:return function(e,f){return function(){return e.apply(f(this),arguments)}}(d,s)}},
fj(a,b,c,d){if(c)return A.i_(a,b,d)
return A.hY(b.length,d,a,b)},
hZ(a,b,c,d){var s=A.fh,r=A.hW
switch(b?-1:a){case 0:throw A.h(new A.cD("Intercepted function with no arguments."))
case 1:return function(e,f,g){return function(){return f(this)[e](g(this))}}(c,r,s)
case 2:return function(e,f,g){return function(h){return f(this)[e](g(this),h)}}(c,r,s)
case 3:return function(e,f,g){return function(h,i){return f(this)[e](g(this),h,i)}}(c,r,s)
case 4:return function(e,f,g){return function(h,i,j){return f(this)[e](g(this),h,i,j)}}(c,r,s)
case 5:return function(e,f,g){return function(h,i,j,k){return f(this)[e](g(this),h,i,j,k)}}(c,r,s)
case 6:return function(e,f,g){return function(h,i,j,k,l){return f(this)[e](g(this),h,i,j,k,l)}}(c,r,s)
default:return function(e,f,g){return function(){var q=[g(this)]
Array.prototype.push.apply(q,arguments)
return e.apply(f(this),q)}}(d,r,s)}},
i_(a,b,c){var s,r
if($.ff==null)$.ff=A.fe("interceptor")
if($.fg==null)$.fg=A.fe("receiver")
s=b.length
r=A.hZ(s,c,a,b)
return r},
eX(a){return A.i0(a)},
hV(a,b){return A.c0(v.typeUniverse,A.bi(a.a),b)},
fh(a){return a.a},
hW(a){return a.b},
fe(a){var s,r,q,p=new A.aO("receiver","interceptor"),o=Object.getOwnPropertyNames(p)
o.$flags=1
s=o
for(o=s.length,r=0;r<o;++r){q=s[r]
if(p[q]===a)return q}throw A.h(A.al("Field name "+a+" not found.",null))},
k6(a){return v.getIsolateTag(a)},
l5(a,b,c){Object.defineProperty(a,b,{value:c,enumerable:false,writable:true,configurable:true})},
ke(a){var s,r,q,p,o,n=A.bc($.hq.$1(a)),m=$.ea[n]
if(m!=null){Object.defineProperty(a,v.dispatchPropertyName,{value:m,enumerable:false,writable:true,configurable:true})
return m.i}s=$.eh[n]
if(s!=null)return s
r=v.interceptorsByTag[n]
if(r==null){q=A.h2($.hi.$2(a,n))
if(q!=null){m=$.ea[q]
if(m!=null){Object.defineProperty(a,v.dispatchPropertyName,{value:m,enumerable:false,writable:true,configurable:true})
return m.i}s=$.eh[q]
if(s!=null)return s
r=v.interceptorsByTag[q]
n=q}}if(r==null)return null
s=r.prototype
p=n[0]
if(p==="!"){m=A.er(s)
$.ea[n]=m
Object.defineProperty(a,v.dispatchPropertyName,{value:m,enumerable:false,writable:true,configurable:true})
return m.i}if(p==="~"){$.eh[n]=s
return s}if(p==="-"){o=A.er(s)
Object.defineProperty(Object.getPrototypeOf(a),v.dispatchPropertyName,{value:o,enumerable:false,writable:true,configurable:true})
return o.i}if(p==="+")return A.hu(a,s)
if(p==="*")throw A.h(A.fB(n))
if(v.leafTags[n]===true){o=A.er(s)
Object.defineProperty(Object.getPrototypeOf(a),v.dispatchPropertyName,{value:o,enumerable:false,writable:true,configurable:true})
return o.i}else return A.hu(a,s)},
hu(a,b){var s=Object.getPrototypeOf(a)
Object.defineProperty(s,v.dispatchPropertyName,{value:J.f2(b,s,null,null),enumerable:false,writable:true,configurable:true})
return b},
er(a){return J.f2(a,!1,null,!!a.$ibv)},
kg(a,b,c){var s=b.prototype
if(v.leafTags[a]===true)return A.er(s)
else return J.f2(s,c,null,null)},
ka(){if(!0===$.f_)return
$.f_=!0
A.kb()},
kb(){var s,r,q,p,o,n,m,l
$.ea=Object.create(null)
$.eh=Object.create(null)
A.k9()
s=v.interceptorsByTag
r=Object.getOwnPropertyNames(s)
if(typeof window!="undefined"){window
q=function(){}
for(p=0;p<r.length;++p){o=r[p]
n=$.hv.$1(o)
if(n!=null){m=A.kg(o,s[o],n)
if(m!=null){Object.defineProperty(n,v.dispatchPropertyName,{value:m,enumerable:false,writable:true,configurable:true})
q.prototype=n}}}}for(p=0;p<r.length;++p){o=r[p]
if(/^[A-Za-z_]/.test(o)){l=s[o]
s["!"+o]=l
s["~"+o]=l
s["-"+o]=l
s["+"+o]=l
s["*"+o]=l}}},
k9(){var s,r,q,p,o,n,m=B.C()
m=A.bf(B.D,A.bf(B.E,A.bf(B.t,A.bf(B.t,A.bf(B.F,A.bf(B.G,A.bf(B.H(B.r),m)))))))
if(typeof dartNativeDispatchHooksTransformer!="undefined"){s=dartNativeDispatchHooksTransformer
if(typeof s=="function")s=[s]
if(Array.isArray(s))for(r=0;r<s.length;++r){q=s[r]
if(typeof q=="function")m=q(m)||m}}p=m.getTag
o=m.getUnknownTag
n=m.prototypeForTag
$.hq=new A.ee(p)
$.hi=new A.ef(o)
$.hv=new A.eg(n)},
bf(a,b){return a(b)||b},
k2(a,b){var s=b.length,r=v.rttc[""+s+";"+a]
if(r==null)return null
if(s===0)return r
if(s===r.length)return r.apply(null,b)
return r(b)},
kh(a){if(/[[\]{}()*+?.\\^$|]/.test(a))return a.replace(/[[\]{}()*+?.\\^$|]/g,"\\$&")
return a},
bW:function bW(a,b){this.a=a
this.b=b},
X:function X(a,b,c){this.a=a
this.b=b
this.c=c},
bm:function bm(){},
bn:function bn(a,b,c){this.a=a
this.b=b
this.$ti=c},
df:function df(a){this.a=a},
bG:function bG(){},
dn:function dn(a,b,c,d,e,f){var _=this
_.a=a
_.b=b
_.c=c
_.d=d
_.e=e
_.f=f},
bE:function bE(){},
cv:function cv(a,b,c){this.a=a
this.b=b
this.c=c},
cH:function cH(a){this.a=a},
db:function db(a){this.a=a},
bX:function bX(a){this.a=a
this.b=null},
am:function am(){},
ci:function ci(){},
cj:function cj(){},
cF:function cF(){},
cE:function cE(){},
aO:function aO(a,b){this.a=a
this.b=b},
cD:function cD(a){this.a=a},
ap:function ap(a){var _=this
_.a=0
_.f=_.e=_.d=_.c=_.b=null
_.r=0
_.$ti=a},
d7:function d7(a,b){var _=this
_.a=a
_.b=b
_.d=_.c=null},
d8:function d8(a,b){this.a=a
this.$ti=b},
aA:function aA(a,b,c,d){var _=this
_.a=a
_.b=b
_.c=c
_.d=null
_.$ti=d},
d9:function d9(a,b){this.a=a
this.$ti=b},
ab:function ab(a,b,c,d){var _=this
_.a=a
_.b=b
_.c=c
_.d=null
_.$ti=d},
ee:function ee(a){this.a=a},
ef:function ef(a){this.a=a},
eg:function eg(a){this.a=a},
aj:function aj(){},
b8:function b8(){},
b9:function b9(){},
kt(a){throw A.x(A.fo(a),new Error())},
k(){throw A.x(A.m(""),new Error())},
hx(){throw A.x(A.fo(""),new Error())},
dD(){var s=new A.dC()
return s.b=s},
dC:function dC(){this.b=null},
jk(a){return a},
ia(a){return new Uint8Array(a)},
eQ(a,b,c){if(a>>>0!==a||a>=c)throw A.h(A.e9(b,a))},
bC:function bC(){},
ae:function ae(){},
bB:function bB(){},
cx:function cx(){},
bD:function bD(){},
bS:function bS(){},
bT:function bT(){},
eH(a,b){var s=b.c
return s==null?b.c=A.bZ(a,"cq",[b.x]):s},
fw(a){var s=a.w
if(s===6||s===7)return A.fw(a.x)
return s===11||s===12},
ik(a){return a.as},
cZ(a){return A.dZ(v.typeUniverse,a,!1)},
aH(a1,a2,a3,a4){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0=a2.w
switch(a0){case 5:case 1:case 2:case 3:case 4:return a2
case 6:s=a2.x
r=A.aH(a1,s,a3,a4)
if(r===s)return a2
return A.fQ(a1,r,!0)
case 7:s=a2.x
r=A.aH(a1,s,a3,a4)
if(r===s)return a2
return A.fP(a1,r,!0)
case 8:q=a2.y
p=A.be(a1,q,a3,a4)
if(p===q)return a2
return A.bZ(a1,a2.x,p)
case 9:o=a2.x
n=A.aH(a1,o,a3,a4)
m=a2.y
l=A.be(a1,m,a3,a4)
if(n===o&&l===m)return a2
return A.eK(a1,n,l)
case 10:k=a2.x
j=a2.y
i=A.be(a1,j,a3,a4)
if(i===j)return a2
return A.fR(a1,k,i)
case 11:h=a2.x
g=A.aH(a1,h,a3,a4)
f=a2.y
e=A.jO(a1,f,a3,a4)
if(g===h&&e===f)return a2
return A.fO(a1,g,e)
case 12:d=a2.y
a4+=d.length
c=A.be(a1,d,a3,a4)
o=a2.x
n=A.aH(a1,o,a3,a4)
if(c===d&&n===o)return a2
return A.eL(a1,n,c,!0)
case 13:b=a2.x
if(b<a4)return a2
a=a3[b-a4]
if(a==null)return a2
return a
default:throw A.h(A.cf("Attempted to substitute unexpected RTI kind "+a0))}},
be(a,b,c,d){var s,r,q,p,o=b.length,n=A.e2(o)
for(s=!1,r=0;r<o;++r){q=b[r]
p=A.aH(a,q,c,d)
if(p!==q)s=!0
n[r]=p}return s?n:b},
jP(a,b,c,d){var s,r,q,p,o,n,m=b.length,l=A.e2(m)
for(s=!1,r=0;r<m;r+=3){q=b[r]
p=b[r+1]
o=b[r+2]
n=A.aH(a,o,c,d)
if(n!==o)s=!0
l.splice(r,3,q,p,n)}return s?l:b},
jO(a,b,c,d){var s,r=b.a,q=A.be(a,r,c,d),p=b.b,o=A.be(a,p,c,d),n=b.c,m=A.jP(a,n,c,d)
if(q===r&&o===p&&m===n)return b
s=new A.cS()
s.a=q
s.b=o
s.c=m
return s},
j(a,b){a[v.arrayRti]=b
return a},
hm(a){var s=a.$S
if(s!=null){if(typeof s=="number")return A.k7(s)
return a.$S()}return null},
kc(a,b){var s
if(A.fw(b))if(a instanceof A.am){s=A.hm(a)
if(s!=null)return s}return A.bi(a)},
bi(a){if(a instanceof A.q)return A.N(a)
if(Array.isArray(a))return A.a5(a)
return A.eR(J.aJ(a))},
a5(a){var s=a[v.arrayRti],r=t.b
if(s==null)return r
if(s.constructor!==r.constructor)return r
return s},
N(a){var s=a.$ti
return s!=null?s:A.eR(a)},
eR(a){var s=a.constructor,r=s.$ccache
if(r!=null)return r
return A.js(a,s)},
js(a,b){var s=a instanceof A.am?Object.getPrototypeOf(Object.getPrototypeOf(a)).constructor:b,r=A.iR(v.typeUniverse,s.name)
b.$ccache=r
return r},
k7(a){var s,r=v.types,q=r[a]
if(typeof q=="string"){s=A.dZ(v.typeUniverse,q,!1)
r[a]=s
return s}return q},
eZ(a){return A.aI(A.N(a))},
eV(a){var s
if(a instanceof A.aj)return A.k4(a.$r,a.al())
s=a instanceof A.am?A.hm(a):null
if(s!=null)return s
if(t.dm.b(a))return J.hT(a).a
if(Array.isArray(a))return A.a5(a)
return A.bi(a)},
aI(a){var s=a.r
return s==null?a.r=new A.dY(a):s},
k4(a,b){var s,r,q=b,p=q.length
if(p===0)return t.bQ
if(0>=p)return A.a(q,0)
s=A.c0(v.typeUniverse,A.eV(q[0]),"@<0>")
for(r=1;r<p;++r){if(!(r<q.length))return A.a(q,r)
s=A.fS(v.typeUniverse,s,A.eV(q[r]))}return A.c0(v.typeUniverse,s,a)},
f7(a){return A.aI(A.dZ(v.typeUniverse,a,!1))},
jr(a){var s=this
s.b=A.jM(s)
return s.b(a)},
jM(a){var s,r,q,p,o
if(a===t.K)return A.jz
if(A.aK(a))return A.jD
s=a.w
if(s===6)return A.jo
if(s===1)return A.hb
if(s===7)return A.ju
r=A.jL(a)
if(r!=null)return r
if(s===8){q=a.x
if(a.y.every(A.aK)){a.f="$i"+q
if(q==="y")return A.jx
if(a===t.m)return A.jw
return A.jC}}else if(s===10){p=A.k2(a.x,a.y)
o=p==null?A.hb:p
return o==null?A.c5(o):o}return A.jm},
jL(a){if(a.w===8){if(a===t.S)return A.h9
if(a===t.i||a===t.H)return A.jy
if(a===t.N)return A.jB
if(a===t.y)return A.eS}return null},
jq(a){var s=this,r=A.jl
if(A.aK(s))r=A.ji
else if(s===t.K)r=A.c5
else if(A.bj(s)){r=A.jn
if(s===t.h6)r=A.jf
else if(s===t.dk)r=A.h2
else if(s===t.fQ)r=A.jc
else if(s===t.cg)r=A.h1
else if(s===t.cD)r=A.je
else if(s===t.an)r=A.jh}else if(s===t.S)r=A.au
else if(s===t.N)r=A.bc
else if(s===t.y)r=A.jb
else if(s===t.H)r=A.eP
else if(s===t.i)r=A.jd
else if(s===t.m)r=A.jg
s.a=r
return s.a(a)},
jm(a){var s=this
if(a==null)return A.bj(s)
return A.hr(v.typeUniverse,A.kc(a,s),s)},
jo(a){if(a==null)return!0
return this.x.b(a)},
jC(a){var s,r=this
if(a==null)return A.bj(r)
s=r.f
if(a instanceof A.q)return!!a[s]
return!!J.aJ(a)[s]},
jx(a){var s,r=this
if(a==null)return A.bj(r)
if(typeof a!="object")return!1
if(Array.isArray(a))return!0
s=r.f
if(a instanceof A.q)return!!a[s]
return!!J.aJ(a)[s]},
jw(a){var s=this
if(a==null)return!1
if(typeof a=="object"){if(a instanceof A.q)return!!a[s.f]
return!0}if(typeof a=="function")return!0
return!1},
ha(a){if(typeof a=="object"){if(a instanceof A.q)return t.m.b(a)
return!0}if(typeof a=="function")return!0
return!1},
jl(a){var s=this
if(a==null){if(A.bj(s))return a}else if(s.b(a))return a
throw A.x(A.h5(a,s),new Error())},
jn(a){var s=this
if(a==null||s.b(a))return a
throw A.x(A.h5(a,s),new Error())},
h5(a,b){return new A.ba("TypeError: "+A.fI(a,A.K(b,null)))},
jV(a,b,c,d){if(A.hr(v.typeUniverse,a,b))return a
throw A.x(A.iJ("The type argument '"+A.K(a,null)+"' is not a subtype of the type variable bound '"+A.K(b,null)+"' of type variable '"+c+"' in '"+d+"'."),new Error())},
fI(a,b){return A.d5(a)+": type '"+A.K(A.eV(a),null)+"' is not a subtype of type '"+b+"'"},
iJ(a){return new A.ba("TypeError: "+a)},
Y(a,b){return new A.ba("TypeError: "+A.fI(a,b))},
ju(a){var s=this
return s.x.b(a)||A.eH(v.typeUniverse,s).b(a)},
jz(a){return a!=null},
c5(a){if(a!=null)return a
throw A.x(A.Y(a,"Object"),new Error())},
jD(a){return!0},
ji(a){return a},
hb(a){return!1},
eS(a){return!0===a||!1===a},
jb(a){if(!0===a)return!0
if(!1===a)return!1
throw A.x(A.Y(a,"bool"),new Error())},
jc(a){if(!0===a)return!0
if(!1===a)return!1
if(a==null)return a
throw A.x(A.Y(a,"bool?"),new Error())},
jd(a){if(typeof a=="number")return a
throw A.x(A.Y(a,"double"),new Error())},
je(a){if(typeof a=="number")return a
if(a==null)return a
throw A.x(A.Y(a,"double?"),new Error())},
h9(a){return typeof a=="number"&&Math.floor(a)===a},
au(a){if(typeof a=="number"&&Math.floor(a)===a)return a
throw A.x(A.Y(a,"int"),new Error())},
jf(a){if(typeof a=="number"&&Math.floor(a)===a)return a
if(a==null)return a
throw A.x(A.Y(a,"int?"),new Error())},
jy(a){return typeof a=="number"},
eP(a){if(typeof a=="number")return a
throw A.x(A.Y(a,"num"),new Error())},
h1(a){if(typeof a=="number")return a
if(a==null)return a
throw A.x(A.Y(a,"num?"),new Error())},
jB(a){return typeof a=="string"},
bc(a){if(typeof a=="string")return a
throw A.x(A.Y(a,"String"),new Error())},
h2(a){if(typeof a=="string")return a
if(a==null)return a
throw A.x(A.Y(a,"String?"),new Error())},
jg(a){if(A.ha(a))return a
throw A.x(A.Y(a,"JSObject"),new Error())},
jh(a){if(a==null)return a
if(A.ha(a))return a
throw A.x(A.Y(a,"JSObject?"),new Error())},
he(a,b){var s,r,q
for(s="",r="",q=0;q<a.length;++q,r=", ")s+=r+A.K(a[q],b)
return s},
jH(a,b){var s,r,q,p,o,n,m=a.x,l=a.y
if(""===m)return"("+A.he(l,b)+")"
s=l.length
r=m.split(",")
q=r.length-s
for(p="(",o="",n=0;n<s;++n,o=", "){p+=o
if(q===0)p+="{"
p+=A.K(l[n],b)
if(q>=0)p+=" "+r[q];++q}return p+"})"},
h7(a3,a4,a5){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1=", ",a2=null
if(a5!=null){s=a5.length
if(a4==null)a4=A.j([],t.s)
else a2=a4.length
r=a4.length
for(q=s;q>0;--q)B.b.k(a4,"T"+(r+q))
for(p=t.X,o="<",n="",q=0;q<s;++q,n=a1){m=a4.length
l=m-1-q
if(!(l>=0))return A.a(a4,l)
o=o+n+a4[l]
k=a5[q]
j=k.w
if(!(j===2||j===3||j===4||j===5||k===p))o+=" extends "+A.K(k,a4)}o+=">"}else o=""
p=a3.x
i=a3.y
h=i.a
g=h.length
f=i.b
e=f.length
d=i.c
c=d.length
b=A.K(p,a4)
for(a="",a0="",q=0;q<g;++q,a0=a1)a+=a0+A.K(h[q],a4)
if(e>0){a+=a0+"["
for(a0="",q=0;q<e;++q,a0=a1)a+=a0+A.K(f[q],a4)
a+="]"}if(c>0){a+=a0+"{"
for(a0="",q=0;q<c;q+=3,a0=a1){a+=a0
if(d[q+1])a+="required "
a+=A.K(d[q+2],a4)+" "+d[q]}a+="}"}if(a2!=null){a4.toString
a4.length=a2}return o+"("+a+") => "+b},
K(a,b){var s,r,q,p,o,n,m,l=a.w
if(l===5)return"erased"
if(l===2)return"dynamic"
if(l===3)return"void"
if(l===1)return"Never"
if(l===4)return"any"
if(l===6){s=a.x
r=A.K(s,b)
q=s.w
return(q===11||q===12?"("+r+")":r)+"?"}if(l===7)return"FutureOr<"+A.K(a.x,b)+">"
if(l===8){p=A.jQ(a.x)
o=a.y
return o.length>0?p+("<"+A.he(o,b)+">"):p}if(l===10)return A.jH(a,b)
if(l===11)return A.h7(a,b,null)
if(l===12)return A.h7(a.x,b,a.y)
if(l===13){n=a.x
m=b.length
n=m-1-n
if(!(n>=0&&n<m))return A.a(b,n)
return b[n]}return"?"},
jQ(a){var s=v.mangledGlobalNames[a]
if(s!=null)return s
return"minified:"+a},
iS(a,b){var s=a.tR[b]
while(typeof s=="string")s=a.tR[s]
return s},
iR(a,b){var s,r,q,p,o,n=a.eT,m=n[b]
if(m==null)return A.dZ(a,b,!1)
else if(typeof m=="number"){s=m
r=A.c_(a,5,"#")
q=A.e2(s)
for(p=0;p<s;++p)q[p]=r
o=A.bZ(a,b,q)
n[b]=o
return o}else return m},
iQ(a,b){return A.h_(a.tR,b)},
iP(a,b){return A.h_(a.eT,b)},
dZ(a,b,c){var s,r=a.eC,q=r.get(b)
if(q!=null)return q
s=A.fM(A.fK(a,null,b,!1))
r.set(b,s)
return s},
c0(a,b,c){var s,r,q=b.z
if(q==null)q=b.z=new Map()
s=q.get(c)
if(s!=null)return s
r=A.fM(A.fK(a,b,c,!0))
q.set(c,r)
return r},
fS(a,b,c){var s,r,q,p=b.Q
if(p==null)p=b.Q=new Map()
s=c.as
r=p.get(s)
if(r!=null)return r
q=A.eK(a,b,c.w===9?c.y:[c])
p.set(s,q)
return q},
at(a,b){b.a=A.jq
b.b=A.jr
return b},
c_(a,b,c){var s,r,q=a.eC.get(c)
if(q!=null)return q
s=new A.a0(null,null)
s.w=b
s.as=c
r=A.at(a,s)
a.eC.set(c,r)
return r},
fQ(a,b,c){var s,r=b.as+"?",q=a.eC.get(r)
if(q!=null)return q
s=A.iN(a,b,r,c)
a.eC.set(r,s)
return s},
iN(a,b,c,d){var s,r,q
if(d){s=b.w
r=!0
if(!A.aK(b))if(!(b===t.P||b===t.T))if(s!==6)r=s===7&&A.bj(b.x)
if(r)return b
else if(s===1)return t.P}q=new A.a0(null,null)
q.w=6
q.x=b
q.as=c
return A.at(a,q)},
fP(a,b,c){var s,r=b.as+"/",q=a.eC.get(r)
if(q!=null)return q
s=A.iL(a,b,r,c)
a.eC.set(r,s)
return s},
iL(a,b,c,d){var s,r
if(d){s=b.w
if(A.aK(b)||b===t.K)return b
else if(s===1)return A.bZ(a,"cq",[b])
else if(b===t.P||b===t.T)return t.eH}r=new A.a0(null,null)
r.w=7
r.x=b
r.as=c
return A.at(a,r)},
iO(a,b){var s,r,q=""+b+"^",p=a.eC.get(q)
if(p!=null)return p
s=new A.a0(null,null)
s.w=13
s.x=b
s.as=q
r=A.at(a,s)
a.eC.set(q,r)
return r},
bY(a){var s,r,q,p=a.length
for(s="",r="",q=0;q<p;++q,r=",")s+=r+a[q].as
return s},
iK(a){var s,r,q,p,o,n=a.length
for(s="",r="",q=0;q<n;q+=3,r=","){p=a[q]
o=a[q+1]?"!":":"
s+=r+p+o+a[q+2].as}return s},
bZ(a,b,c){var s,r,q,p=b
if(c.length>0)p+="<"+A.bY(c)+">"
s=a.eC.get(p)
if(s!=null)return s
r=new A.a0(null,null)
r.w=8
r.x=b
r.y=c
if(c.length>0)r.c=c[0]
r.as=p
q=A.at(a,r)
a.eC.set(p,q)
return q},
eK(a,b,c){var s,r,q,p,o,n
if(b.w===9){s=b.x
r=b.y.concat(c)}else{r=c
s=b}q=s.as+(";<"+A.bY(r)+">")
p=a.eC.get(q)
if(p!=null)return p
o=new A.a0(null,null)
o.w=9
o.x=s
o.y=r
o.as=q
n=A.at(a,o)
a.eC.set(q,n)
return n},
fR(a,b,c){var s,r,q="+"+(b+"("+A.bY(c)+")"),p=a.eC.get(q)
if(p!=null)return p
s=new A.a0(null,null)
s.w=10
s.x=b
s.y=c
s.as=q
r=A.at(a,s)
a.eC.set(q,r)
return r},
fO(a,b,c){var s,r,q,p,o,n=b.as,m=c.a,l=m.length,k=c.b,j=k.length,i=c.c,h=i.length,g="("+A.bY(m)
if(j>0){s=l>0?",":""
g+=s+"["+A.bY(k)+"]"}if(h>0){s=l>0?",":""
g+=s+"{"+A.iK(i)+"}"}r=n+(g+")")
q=a.eC.get(r)
if(q!=null)return q
p=new A.a0(null,null)
p.w=11
p.x=b
p.y=c
p.as=r
o=A.at(a,p)
a.eC.set(r,o)
return o},
eL(a,b,c,d){var s,r=b.as+("<"+A.bY(c)+">"),q=a.eC.get(r)
if(q!=null)return q
s=A.iM(a,b,c,r,d)
a.eC.set(r,s)
return s},
iM(a,b,c,d,e){var s,r,q,p,o,n,m,l
if(e){s=c.length
r=A.e2(s)
for(q=0,p=0;p<s;++p){o=c[p]
if(o.w===1){r[p]=o;++q}}if(q>0){n=A.aH(a,b,r,0)
m=A.be(a,c,r,0)
return A.eL(a,n,m,c!==m)}}l=new A.a0(null,null)
l.w=12
l.x=b
l.y=c
l.as=d
return A.at(a,l)},
fK(a,b,c,d){return{u:a,e:b,r:c,s:[],p:0,n:d}},
fM(a){var s,r,q,p,o,n,m,l=a.r,k=a.s
for(s=l.length,r=0;r<s;){q=l.charCodeAt(r)
if(q>=48&&q<=57)r=A.iD(r+1,q,l,k)
else if((((q|32)>>>0)-97&65535)<26||q===95||q===36||q===124)r=A.fL(a,r,l,k,!1)
else if(q===46)r=A.fL(a,r,l,k,!0)
else{++r
switch(q){case 44:break
case 58:k.push(!1)
break
case 33:k.push(!0)
break
case 59:k.push(A.aF(a.u,a.e,k.pop()))
break
case 94:k.push(A.iO(a.u,k.pop()))
break
case 35:k.push(A.c_(a.u,5,"#"))
break
case 64:k.push(A.c_(a.u,2,"@"))
break
case 126:k.push(A.c_(a.u,3,"~"))
break
case 60:k.push(a.p)
a.p=k.length
break
case 62:A.iF(a,k)
break
case 38:A.iE(a,k)
break
case 63:p=a.u
k.push(A.fQ(p,A.aF(p,a.e,k.pop()),a.n))
break
case 47:p=a.u
k.push(A.fP(p,A.aF(p,a.e,k.pop()),a.n))
break
case 40:k.push(-3)
k.push(a.p)
a.p=k.length
break
case 41:A.iC(a,k)
break
case 91:k.push(a.p)
a.p=k.length
break
case 93:o=k.splice(a.p)
A.fN(a.u,a.e,o)
a.p=k.pop()
k.push(o)
k.push(-1)
break
case 123:k.push(a.p)
a.p=k.length
break
case 125:o=k.splice(a.p)
A.iH(a.u,a.e,o)
a.p=k.pop()
k.push(o)
k.push(-2)
break
case 43:n=l.indexOf("(",r)
k.push(l.substring(r,n))
k.push(-4)
k.push(a.p)
a.p=k.length
r=n+1
break
default:throw"Bad character "+q}}}m=k.pop()
return A.aF(a.u,a.e,m)},
iD(a,b,c,d){var s,r,q=b-48
for(s=c.length;a<s;++a){r=c.charCodeAt(a)
if(!(r>=48&&r<=57))break
q=q*10+(r-48)}d.push(q)
return a},
fL(a,b,c,d,e){var s,r,q,p,o,n,m=b+1
for(s=c.length;m<s;++m){r=c.charCodeAt(m)
if(r===46){if(e)break
e=!0}else{if(!((((r|32)>>>0)-97&65535)<26||r===95||r===36||r===124))q=r>=48&&r<=57
else q=!0
if(!q)break}}p=c.substring(b,m)
if(e){s=a.u
o=a.e
if(o.w===9)o=o.x
n=A.iS(s,o.x)[p]
if(n==null)A.l('No "'+p+'" in "'+A.ik(o)+'"')
d.push(A.c0(s,o,n))}else d.push(p)
return m},
iF(a,b){var s,r=a.u,q=A.fJ(a,b),p=b.pop()
if(typeof p=="string")b.push(A.bZ(r,p,q))
else{s=A.aF(r,a.e,p)
switch(s.w){case 11:b.push(A.eL(r,s,q,a.n))
break
default:b.push(A.eK(r,s,q))
break}}},
iC(a,b){var s,r,q,p=a.u,o=b.pop(),n=null,m=null
if(typeof o=="number")switch(o){case-1:n=b.pop()
break
case-2:m=b.pop()
break
default:b.push(o)
break}else b.push(o)
s=A.fJ(a,b)
o=b.pop()
switch(o){case-3:o=b.pop()
if(n==null)n=p.sEA
if(m==null)m=p.sEA
r=A.aF(p,a.e,o)
q=new A.cS()
q.a=s
q.b=n
q.c=m
b.push(A.fO(p,r,q))
return
case-4:b.push(A.fR(p,b.pop(),s))
return
default:throw A.h(A.cf("Unexpected state under `()`: "+A.o(o)))}},
iE(a,b){var s=b.pop()
if(0===s){b.push(A.c_(a.u,1,"0&"))
return}if(1===s){b.push(A.c_(a.u,4,"1&"))
return}throw A.h(A.cf("Unexpected extended operation "+A.o(s)))},
fJ(a,b){var s=b.splice(a.p)
A.fN(a.u,a.e,s)
a.p=b.pop()
return s},
aF(a,b,c){if(typeof c=="string")return A.bZ(a,c,a.sEA)
else if(typeof c=="number"){b.toString
return A.iG(a,b,c)}else return c},
fN(a,b,c){var s,r=c.length
for(s=0;s<r;++s)c[s]=A.aF(a,b,c[s])},
iH(a,b,c){var s,r=c.length
for(s=2;s<r;s+=3)c[s]=A.aF(a,b,c[s])},
iG(a,b,c){var s,r,q=b.w
if(q===9){if(c===0)return b.x
s=b.y
r=s.length
if(c<=r)return s[c-1]
c-=r
b=b.x
q=b.w}else if(c===0)return b
if(q!==8)throw A.h(A.cf("Indexed base must be an interface type"))
s=b.y
if(c<=s.length)return s[c-1]
throw A.h(A.cf("Bad index "+c+" for "+b.h(0)))},
hr(a,b,c){var s,r=b.d
if(r==null)r=b.d=new Map()
s=r.get(c)
if(s==null){s=A.z(a,b,null,c,null)
r.set(c,s)}return s},
z(a,b,c,d,e){var s,r,q,p,o,n,m,l,k,j,i
if(b===d)return!0
if(A.aK(d))return!0
s=b.w
if(s===4)return!0
if(A.aK(b))return!1
if(b.w===1)return!0
r=s===13
if(r)if(A.z(a,c[b.x],c,d,e))return!0
q=d.w
p=t.P
if(b===p||b===t.T){if(q===7)return A.z(a,b,c,d.x,e)
return d===p||d===t.T||q===6}if(d===t.K){if(s===7)return A.z(a,b.x,c,d,e)
return s!==6}if(s===7){if(!A.z(a,b.x,c,d,e))return!1
return A.z(a,A.eH(a,b),c,d,e)}if(s===6)return A.z(a,p,c,d,e)&&A.z(a,b.x,c,d,e)
if(q===7){if(A.z(a,b,c,d.x,e))return!0
return A.z(a,b,c,A.eH(a,d),e)}if(q===6)return A.z(a,b,c,p,e)||A.z(a,b,c,d.x,e)
if(r)return!1
p=s!==11
if((!p||s===12)&&d===t.Z)return!0
o=s===10
if(o&&d===t.gT)return!0
if(q===12){if(b===t.g)return!0
if(s!==12)return!1
n=b.y
m=d.y
l=n.length
if(l!==m.length)return!1
c=c==null?n:n.concat(c)
e=e==null?m:m.concat(e)
for(k=0;k<l;++k){j=n[k]
i=m[k]
if(!A.z(a,j,c,i,e)||!A.z(a,i,e,j,c))return!1}return A.h8(a,b.x,c,d.x,e)}if(q===11){if(b===t.g)return!0
if(p)return!1
return A.h8(a,b,c,d,e)}if(s===8){if(q!==8)return!1
return A.jv(a,b,c,d,e)}if(o&&q===10)return A.jA(a,b,c,d,e)
return!1},
h8(a3,a4,a5,a6,a7){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2
if(!A.z(a3,a4.x,a5,a6.x,a7))return!1
s=a4.y
r=a6.y
q=s.a
p=r.a
o=q.length
n=p.length
if(o>n)return!1
m=n-o
l=s.b
k=r.b
j=l.length
i=k.length
if(o+j<n+i)return!1
for(h=0;h<o;++h){g=q[h]
if(!A.z(a3,p[h],a7,g,a5))return!1}for(h=0;h<m;++h){g=l[h]
if(!A.z(a3,p[o+h],a7,g,a5))return!1}for(h=0;h<i;++h){g=l[m+h]
if(!A.z(a3,k[h],a7,g,a5))return!1}f=s.c
e=r.c
d=f.length
c=e.length
for(b=0,a=0;a<c;a+=3){a0=e[a]
for(;;){if(b>=d)return!1
a1=f[b]
b+=3
if(a0<a1)return!1
a2=f[b-2]
if(a1<a0){if(a2)return!1
continue}g=e[a+1]
if(a2&&!g)return!1
g=f[b-1]
if(!A.z(a3,e[a+2],a7,g,a5))return!1
break}}while(b<d){if(f[b+1])return!1
b+=3}return!0},
jv(a,b,c,d,e){var s,r,q,p,o,n=b.x,m=d.x
while(n!==m){s=a.tR[n]
if(s==null)return!1
if(typeof s=="string"){n=s
continue}r=s[m]
if(r==null)return!1
q=r.length
p=q>0?new Array(q):v.typeUniverse.sEA
for(o=0;o<q;++o)p[o]=A.c0(a,b,r[o])
return A.h0(a,p,null,c,d.y,e)}return A.h0(a,b.y,null,c,d.y,e)},
h0(a,b,c,d,e,f){var s,r=b.length
for(s=0;s<r;++s)if(!A.z(a,b[s],d,e[s],f))return!1
return!0},
jA(a,b,c,d,e){var s,r=b.y,q=d.y,p=r.length
if(p!==q.length)return!1
if(b.x!==d.x)return!1
for(s=0;s<p;++s)if(!A.z(a,r[s],c,q[s],e))return!1
return!0},
bj(a){var s=a.w,r=!0
if(!(a===t.P||a===t.T))if(!A.aK(a))if(s!==6)r=s===7&&A.bj(a.x)
return r},
aK(a){var s=a.w
return s===2||s===3||s===4||s===5||a===t.X},
h_(a,b){var s,r,q=Object.keys(b),p=q.length
for(s=0;s<p;++s){r=q[s]
a[r]=b[r]}},
e2(a){return a>0?new Array(a):v.typeUniverse.sEA},
a0:function a0(a,b){var _=this
_.a=a
_.b=b
_.r=_.f=_.d=_.c=null
_.w=0
_.as=_.Q=_.z=_.y=_.x=null},
cS:function cS(){this.c=this.b=this.a=null},
dY:function dY(a){this.a=a},
cQ:function cQ(){},
ba:function ba(a){this.a=a},
iu(){var s,r,q
if(self.scheduleImmediate!=null)return A.jS()
if(self.MutationObserver!=null&&self.document!=null){s={}
r=self.document.createElement("div")
q=self.document.createElement("span")
s.a=null
new self.MutationObserver(A.bg(new A.dz(s),1)).observe(r,{childList:true})
return new A.dy(s,r,q)}else if(self.setImmediate!=null)return A.jT()
return A.jU()},
iv(a){self.scheduleImmediate(A.bg(new A.dA(t.M.a(a)),0))},
iw(a){self.setImmediate(A.bg(new A.dB(t.M.a(a)),0))},
ix(a){t.M.a(a)
A.iI(0,a)},
iI(a,b){var s=new A.dW()
s.bz(a,b)
return s},
ew(a){var s
if(t.U.b(a)){s=a.ga5()
if(s!=null)return s}return B.J},
iB(a,b,c){var s,r,q,p={},o=p.a=a
for(s=t._;r=o.a,(r&4)!==0;o=a){a=s.a(o.c)
p.a=a}if(o===b){s=A.il()
b.bC(new A.a8(new A.a2(!0,o,null,"Cannot complete a future with itself"),s))
return}s=r|b.a&1
o.a=s
if((s&24)===0){q=t.F.a(b.c)
b.a=b.a&1|4
b.c=o
o.aS(q)
return}q=b.a7()
b.a6(p.a)
A.b7(b,q)
return},
b7(a,b){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d={},c=d.a=a
for(s=t.n,r=t.F;;){q={}
p=c.a
o=(p&16)===0
n=!o
if(b==null){if(n&&(p&1)===0){m=s.a(c.c)
A.e4(m.a,m.b)}return}q.a=b
l=b.a
for(c=b;l!=null;c=l,l=k){c.a=null
A.b7(d.a,c)
q.a=l
k=l.a}p=d.a
j=p.c
q.b=n
q.c=j
if(o){i=c.c
i=(i&1)!==0||(i&15)===8}else i=!0
if(i){h=c.b.b
if(n){p=p.b===h
p=!(p||p)}else p=!1
if(p){s.a(j)
A.e4(j.a,j.b)
return}g=$.A
if(g!==h)$.A=h
else g=null
c=c.c
if((c&15)===8)new A.dP(q,d,n).$0()
else if(o){if((c&1)!==0)new A.dO(q,j).$0()}else if((c&2)!==0)new A.dN(d,q).$0()
if(g!=null)$.A=g
c=q.c
if(c instanceof A.W){p=q.a.$ti
p=p.i("cq<2>").b(c)||!p.y[1].b(c)}else p=!1
if(p){f=q.a.b
if((c.a&24)!==0){e=r.a(f.c)
f.c=null
b=f.a8(e)
f.a=c.a&30|f.a&1
f.c=c.c
d.a=c
continue}else A.iB(c,f,!0)
return}}f=q.a.b
e=r.a(f.c)
f.c=null
b=f.a8(e)
c=q.b
p=q.c
if(!c){f.$ti.c.a(p)
f.a=8
f.c=p}else{s.a(p)
f.a=f.a&1|16
f.c=p}d.a=f
c=f}},
jI(a,b){var s=t.Q
if(s.b(a))return s.a(a)
s=t.v
if(s.b(a))return s.a(a)
throw A.h(A.fc(a,"onError",u.c))},
jG(){var s,r
for(s=$.bd;s!=null;s=$.bd){$.c7=null
r=s.b
$.bd=r
if(r==null)$.c6=null
s.a.$0()}},
jN(){$.eT=!0
try{A.jG()}finally{$.c7=null
$.eT=!1
if($.bd!=null)$.f9().$1(A.hk())}},
hg(a){var s=new A.cM(a),r=$.c6
if(r==null){$.bd=$.c6=s
if(!$.eT)$.f9().$1(A.hk())}else $.c6=r.b=s},
jK(a){var s,r,q,p=$.bd
if(p==null){A.hg(a)
$.c7=$.c6
return}s=new A.cM(a)
r=$.c7
if(r==null){s.b=p
$.bd=$.c7=s}else{q=r.b
s.b=q
$.c7=r.b=s
if(q==null)$.c6=s}},
e4(a,b){A.jK(new A.e5(a,b))},
hc(a,b,c,d,e){var s,r=$.A
if(r===c)return d.$0()
$.A=c
s=r
try{r=d.$0()
return r}finally{$.A=s}},
hd(a,b,c,d,e,f,g){var s,r=$.A
if(r===c)return d.$1(e)
$.A=c
s=r
try{r=d.$1(e)
return r}finally{$.A=s}},
jJ(a,b,c,d,e,f,g,h,i){var s,r=$.A
if(r===c)return d.$2(e,f)
$.A=c
s=r
try{r=d.$2(e,f)
return r}finally{$.A=s}},
eU(a,b,c,d){t.M.a(d)
if(B.j!==c){d=c.bX(d)
d=d}A.hg(d)},
dz:function dz(a){this.a=a},
dy:function dy(a,b,c){this.a=a
this.b=b
this.c=c},
dA:function dA(a){this.a=a},
dB:function dB(a){this.a=a},
dW:function dW(){},
dX:function dX(a,b){this.a=a
this.b=b},
a8:function a8(a,b){this.a=a
this.b=b},
bR:function bR(a,b,c,d,e){var _=this
_.a=null
_.b=a
_.c=b
_.d=c
_.e=d
_.$ti=e},
W:function W(a,b){var _=this
_.a=0
_.b=a
_.c=null
_.$ti=b},
dK:function dK(a,b){this.a=a
this.b=b},
dM:function dM(a,b){this.a=a
this.b=b},
dL:function dL(a,b){this.a=a
this.b=b},
dP:function dP(a,b,c){this.a=a
this.b=b
this.c=c},
dQ:function dQ(a,b){this.a=a
this.b=b},
dR:function dR(a){this.a=a},
dO:function dO(a,b){this.a=a
this.b=b},
dN:function dN(a,b){this.a=a
this.b=b},
cM:function cM(a){this.a=a
this.b=null},
bK:function bK(){},
dl:function dl(a,b){this.a=a
this.b=b},
dm:function dm(a,b){this.a=a
this.b=b},
c4:function c4(){},
cT:function cT(){},
dU:function dU(a,b){this.a=a
this.b=b},
dV:function dV(a,b,c){this.a=a
this.b=b
this.c=c},
e5:function e5(a,b){this.a=a
this.b=b},
i8(a,b,c){return b.i("@<0>").K(c).i("fp<1,2>").a(A.k5(a,new A.ap(b.i("@<0>").K(c).i("ap<1,2>"))))},
fq(a,b){return new A.ap(a.i("@<0>").K(b).i("ap<1,2>"))},
eB(a){var s,r
if(A.f0(a))return"{...}"
s=new A.H("")
try{r={}
B.b.k($.T,a)
s.a+="{"
r.a=!0
a.a2(0,new A.da(r,s))
s.a+="}"}finally{if(0>=$.T.length)return A.a($.T,-1)
$.T.pop()}r=s.a
return r.charCodeAt(0)==0?r:r},
G:function G(){},
by:function by(){},
da:function da(a,b){this.a=a
this.b=b},
cW:function cW(){},
bz:function bz(){},
b1:function b1(a,b){this.a=a
this.$ti=b},
c1:function c1(){},
j8(a,b,c){var s,r,q,p,o=c-b
if(o<=4096)s=$.hN()
else s=new Uint8Array(o)
for(r=J.eb(a),q=0;q<o;++q){p=r.F(a,b+q)
if((p&255)!==p)p=255
s[q]=p}return s},
j7(a,b,c,d){var s=a?$.hM():$.hL()
if(s==null)return null
if(0===c&&d===b.length)return A.fZ(s,b)
return A.fZ(s,b.subarray(c,d))},
fZ(a,b){var s,r
try{s=a.decode(b)
return s}catch(r){}return null},
fd(a,b,c,d,e,f){if(B.d.W(f,4)!==0)throw A.h(A.E("Invalid base64 padding, padded length must be multiple of four, is "+f,a,c))
if(d+e!==f)throw A.h(A.E("Invalid base64 padding, '=' not at the end",a,b))
if(e>2)throw A.h(A.E("Invalid base64 padding, more than two '=' characters",a,b))},
j9(a){switch(a){case 65:return"Missing extension byte"
case 67:return"Unexpected extension byte"
case 69:return"Invalid UTF-8 byte"
case 71:return"Overlong encoding"
case 73:return"Out of unicode range"
case 75:return"Encoded surrogate"
case 77:return"Unfinished UTF-8 octet sequence"
default:return""}},
e1:function e1(){},
e0:function e0(){},
cg:function cg(){},
d1:function d1(){},
aP:function aP(){},
cm:function cm(){},
co:function co(){},
cK:function cK(){},
dt:function dt(a){this.a=a},
e_:function e_(a){this.a=a
this.b=16
this.c=0},
kd(a){var s=A.eD(a,null)
if(s!=null)return s
throw A.h(A.E(a,null,null))},
i2(a,b){a=A.x(a,new Error())
if(a==null)a=A.c5(a)
a.stack=b.h(0)
throw a},
fr(a,b,c,d){var s,r=J.i6(a,d)
if(a!==0&&b!=null)for(s=0;s<a;++s)r[s]=b
return r},
i9(a,b,c){var s,r,q=A.j([],c.i("t<0>"))
for(s=a.length,r=0;r<a.length;a.length===s||(0,A.w)(a),++r)B.b.k(q,c.a(a[r]))
q.$flags=1
return q},
eA(a,b){var s,r
if(Array.isArray(a))return A.j(a.slice(0),b.i("t<0>"))
s=A.j([],b.i("t<0>"))
for(r=J.ev(a);r.A();)B.b.k(s,r.gE())
return s},
fz(a,b,c){var s,r
A.fv(b,"start")
if(c!=null){s=c-b
if(s<0)throw A.h(A.a4(c,b,null,"end",null))
if(s===0)return""}r=A.io(a,b,c)
return r},
io(a,b,c){var s=a.length
if(b>=s)return""
return A.ih(a,b,c==null||c>s?s:c)},
fy(a,b,c){var s=J.ev(b)
if(!s.A())return a
if(c.length===0){do a+=A.o(s.gE())
while(s.A())}else{a+=A.o(s.gE())
while(s.A())a=a+c+A.o(s.gE())}return a},
il(){return A.bh(new Error())},
d5(a){if(typeof a=="number"||A.eS(a)||a==null)return J.cb(a)
if(typeof a=="string")return JSON.stringify(a)
return A.fu(a)},
i3(a,b){A.hl(a,"error",t.K)
A.hl(b,"stackTrace",t.l)
A.i2(a,b)},
cf(a){return new A.ce(a)},
al(a,b){return new A.a2(!1,null,b,a)},
fc(a,b,c){return new A.a2(!0,a,b,c)},
ij(a){var s=null
return new A.aY(s,s,!1,s,s,a)},
a4(a,b,c,d,e){return new A.aY(b,c,!0,a,d,"Invalid value")},
cC(a,b,c){if(0>a||a>c)throw A.h(A.a4(a,0,c,"start",null))
if(b!=null){if(a>b||b>c)throw A.h(A.a4(b,a,c,"end",null))
return b}return c},
fv(a,b){if(a<0)throw A.h(A.a4(a,0,null,b,null))
return a},
fl(a,b,c,d){return new A.cr(b,!0,a,d,"Index out of range")},
b2(a){return new A.bM(a)},
fB(a){return new A.cG(a)},
fx(a){return new A.bJ(a)},
an(a){return new A.cl(a)},
E(a,b,c){return new A.a9(a,b,c)},
i5(a,b,c){var s,r
if(A.f0(a)){if(b==="("&&c===")")return"(...)"
return b+"..."+c}s=A.j([],t.s)
B.b.k($.T,a)
try{A.jE(a,s)}finally{if(0>=$.T.length)return A.a($.T,-1)
$.T.pop()}r=A.fy(b,t.hf.a(s),", ")+c
return r.charCodeAt(0)==0?r:r},
fn(a,b,c){var s,r
if(A.f0(a))return b+"..."+c
s=new A.H(b)
B.b.k($.T,a)
try{r=s
r.a=A.fy(r.a,a,", ")}finally{if(0>=$.T.length)return A.a($.T,-1)
$.T.pop()}s.a+=c
r=s.a
return r.charCodeAt(0)==0?r:r},
jE(a,b){var s,r,q,p,o,n,m,l=a.gN(a),k=0,j=0
for(;;){if(!(k<80||j<3))break
if(!l.A())return
s=A.o(l.gE())
B.b.k(b,s)
k+=s.length+2;++j}if(!l.A()){if(j<=5)return
if(0>=b.length)return A.a(b,-1)
r=b.pop()
if(0>=b.length)return A.a(b,-1)
q=b.pop()}else{p=l.gE();++j
if(!l.A()){if(j<=4){B.b.k(b,A.o(p))
return}r=A.o(p)
if(0>=b.length)return A.a(b,-1)
q=b.pop()
k+=r.length+2}else{o=l.gE();++j
for(;l.A();p=o,o=n){n=l.gE();++j
if(j>100){for(;;){if(!(k>75&&j>3))break
if(0>=b.length)return A.a(b,-1)
k-=b.pop().length+2;--j}B.b.k(b,"...")
return}}q=A.o(p)
r=A.o(o)
k+=r.length+q.length+4}}if(j>b.length+2){k+=5
m="..."}else m=null
for(;;){if(!(k>80&&b.length>3))break
if(0>=b.length)return A.a(b,-1)
k-=b.pop().length+2
if(m==null){k+=5
m="..."}}if(m!=null)B.b.k(b,m)
B.b.k(b,q)
B.b.k(b,r)},
dc(a,b,c,d){var s
if(B.o===c)return A.ip(B.h.gv(a),J.ak(b),$.eu())
if(B.o===d){s=B.h.gv(a)
b=J.ak(b)
c=J.ak(c)
return A.eI(A.as(A.as(A.as($.eu(),s),b),c))}s=B.h.gv(a)
b=J.ak(b)
c=J.ak(c)
d=J.ak(d)
d=A.eI(A.as(A.as(A.as(A.as($.eu(),s),b),c),d))
return d},
it(a5){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2,a3=null,a4=a5.length
if(a4>=5){if(4>=a4)return A.a(a5,4)
s=((a5.charCodeAt(4)^58)*3|a5.charCodeAt(0)^100|a5.charCodeAt(1)^97|a5.charCodeAt(2)^116|a5.charCodeAt(3)^97)>>>0
if(s===0)return A.fC(a4<a4?B.a.n(a5,0,a4):a5,5,a3).gbp()
else if(s===32)return A.fC(B.a.n(a5,5,a4),0,a3).gbp()}r=A.fr(8,0,!1,t.S)
B.b.u(r,0,0)
B.b.u(r,1,-1)
B.b.u(r,2,-1)
B.b.u(r,7,-1)
B.b.u(r,3,0)
B.b.u(r,4,0)
B.b.u(r,5,a4)
B.b.u(r,6,a4)
if(A.hf(a5,0,a4,0,r)>=14)B.b.u(r,7,a4)
q=r[1]
if(q>=0)if(A.hf(a5,0,q,20,r)===20)r[7]=q
p=r[2]+1
o=r[3]
n=r[4]
m=r[5]
l=r[6]
if(l<m)m=l
if(n<p)n=m
else if(n<=q)n=q+1
if(o<p)o=n
k=r[7]<0
j=a3
if(k){k=!1
if(!(p>q+3)){i=o>0
if(!(i&&o+1===n)){if(!B.a.C(a5,"\\",n))if(p>0)h=B.a.C(a5,"\\",p-1)||B.a.C(a5,"\\",p-2)
else h=!1
else h=!0
if(!h){if(!(m<a4&&m===n+2&&B.a.C(a5,"..",n)))h=m>n+2&&B.a.C(a5,"/..",m-3)
else h=!0
if(!h)if(q===4){if(B.a.C(a5,"file",0)){if(p<=0){if(!B.a.C(a5,"/",n)){g="file:///"
s=3}else{g="file://"
s=2}a5=g+B.a.n(a5,n,a4)
m+=s
l+=s
a4=a5.length
p=7
o=7
n=7}else if(n===m){++l
f=m+1
a5=B.a.a0(a5,n,m,"/");++a4
m=f}j="file"}else if(B.a.C(a5,"http",0)){if(i&&o+3===n&&B.a.C(a5,"80",o+1)){l-=3
e=n-3
m-=3
a5=B.a.a0(a5,o,n,"")
a4-=3
n=e}j="http"}}else if(q===5&&B.a.C(a5,"https",0)){if(i&&o+4===n&&B.a.C(a5,"443",o+1)){l-=4
e=n-4
m-=4
a5=B.a.a0(a5,o,n,"")
a4-=3
n=e}j="https"}k=!h}}}}if(k)return new A.cU(a4<a5.length?B.a.n(a5,0,a4):a5,q,p,o,n,m,l,j)
if(j==null)if(q>0)j=A.j1(a5,0,q)
else{if(q===0)A.bb(a5,0,"Invalid empty scheme")
j=""}d=a3
if(p>0){c=q+3
b=c<p?A.j2(a5,c,p-1):""
a=A.iY(a5,p,o,!1)
i=o+1
if(i<n){a0=A.eD(B.a.n(a5,i,n),a3)
d=A.j_(a0==null?A.l(A.E("Invalid port",a5,i)):a0,j)}}else{a=a3
b=""}a1=A.iZ(a5,n,m,a3,j,a!=null)
a2=m<l?A.j0(a5,m+1,l,a3):a3
return A.iT(j,b,a,d,a1,a2,l<a4?A.iX(a5,l+1,a4):a3)},
fE(a){var s=t.N
return B.b.b6(A.j(a.split("&"),t.s),A.fq(s,s),new A.ds(B.u),t.I)},
cJ(a,b,c){throw A.h(A.E("Illegal IPv4 address, "+a,b,c))},
iq(a,b,c,d,e){var s,r,q,p,o,n,m,l,k,j="invalid character"
for(s=a.length,r=b,q=r,p=0,o=0;;){if(q>=c)n=0
else{if(!(q>=0&&q<s))return A.a(a,q)
n=a.charCodeAt(q)}m=n^48
if(m<=9){if(o!==0||q===r){o=o*10+m
if(o<=255){++q
continue}A.cJ("each part must be in the range 0..255",a,r)}A.cJ("parts must not have leading zeros",a,r)}if(q===r){if(q===c)break
A.cJ(j,a,q)}l=p+1
k=e+p
d.$flags&2&&A.aM(d)
if(!(k<16))return A.a(d,k)
d[k]=o
if(n===46){if(l<4){++q
p=l
r=q
o=0
continue}break}if(q===c){if(l===4)return
break}A.cJ(j,a,q)
p=l}A.cJ("IPv4 address should contain exactly 4 parts",a,q)},
ir(a,b,c){var s
if(b===c)throw A.h(A.E("Empty IP address",a,b))
if(!(b>=0&&b<a.length))return A.a(a,b)
if(a.charCodeAt(b)===118){s=A.is(a,b,c)
if(s!=null)throw A.h(s)
return!1}A.fD(a,b,c)
return!0},
is(a,b,c){var s,r,q,p,o,n="Missing hex-digit in IPvFuture address",m=u.f;++b
for(s=a.length,r=b;;r=q){if(r<c){q=r+1
if(!(r>=0&&r<s))return A.a(a,r)
p=a.charCodeAt(r)
if((p^48)<=9)continue
o=p|32
if(o>=97&&o<=102)continue
if(p===46){if(q-1===b)return new A.a9(n,a,q)
r=q
break}return new A.a9("Unexpected character",a,q-1)}if(r-1===b)return new A.a9(n,a,r)
return new A.a9("Missing '.' in IPvFuture address",a,r)}if(r===c)return new A.a9("Missing address in IPvFuture address, host, cursor",null,null)
for(;;){if(!(r>=0&&r<s))return A.a(a,r)
p=a.charCodeAt(r)
if(!(p<128))return A.a(m,p)
if((m.charCodeAt(p)&16)!==0){++r
if(r<c)continue
return null}return new A.a9("Invalid IPvFuture address character",a,r)}},
fD(a3,a4,a5){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1="an address must contain at most 8 parts",a2=new A.dr(a3)
if(a5-a4<2)a2.$2("address is too short",null)
s=new Uint8Array(16)
r=a3.length
if(!(a4>=0&&a4<r))return A.a(a3,a4)
q=-1
p=0
if(a3.charCodeAt(a4)===58){o=a4+1
if(!(o<r))return A.a(a3,o)
if(a3.charCodeAt(o)===58){n=a4+2
m=n
q=0
p=1}else{a2.$2("invalid start colon",a4)
n=a4
m=n}}else{n=a4
m=n}for(l=0,k=!0;;){if(n>=a5)j=0
else{if(!(n<r))return A.a(a3,n)
j=a3.charCodeAt(n)}A:{i=j^48
h=!1
if(i<=9)g=i
else{f=j|32
if(f>=97&&f<=102)g=f-87
else break A
k=h}if(n<m+4){l=l*16+g;++n
continue}a2.$2("an IPv6 part can contain a maximum of 4 hex digits",m)}if(n>m){if(j===46){if(k){if(p<=6){A.iq(a3,m,a5,s,p*2)
p+=2
n=a5
break}a2.$2(a1,m)}break}o=p*2
e=B.d.ao(l,8)
if(!(o<16))return A.a(s,o)
s[o]=e;++o
if(!(o<16))return A.a(s,o)
s[o]=l&255;++p
if(j===58){if(p<8){++n
m=n
l=0
k=!0
continue}a2.$2(a1,n)}break}if(j===58){if(q<0){d=p+1;++n
q=p
p=d
m=n
continue}a2.$2("only one wildcard `::` is allowed",n)}if(q!==p-1)a2.$2("missing part",n)
break}if(n<a5)a2.$2("invalid character",n)
if(p<8){if(q<0)a2.$2("an address without a wildcard must contain exactly 8 parts",a5)
c=q+1
b=p-c
if(b>0){a=c*2
a0=16-b*2
B.x.bs(s,a0,16,s,a)
B.x.c9(s,a,a0,0)}}return s},
iT(a,b,c,d,e,f,g){return new A.c2(a,b,c,d,e,f,g)},
fT(a){if(a==="http")return 80
if(a==="https")return 443
return 0},
bb(a,b,c){throw A.h(A.E(c,a,b))},
j_(a,b){var s=A.fT(b)
if(a===s)return null
return a},
iY(a,b,c,d){var s,r,q,p,o,n,m,l,k
if(b===c)return""
s=a.length
if(!(b>=0&&b<s))return A.a(a,b)
if(a.charCodeAt(b)===91){r=c-1
if(!(r>=0&&r<s))return A.a(a,r)
if(a.charCodeAt(r)!==93)A.bb(a,b,"Missing end `]` to match `[` in host")
q=b+1
if(!(q<s))return A.a(a,q)
p=""
if(a.charCodeAt(q)!==118){o=A.iV(a,q,r)
if(o<r){n=o+1
p=A.fY(a,B.a.C(a,"25",n)?o+3:n,r,"%25")}}else o=r
m=A.ir(a,q,o)
l=B.a.n(a,q,o)
return"["+(m?l.toLowerCase():l)+p+"]"}for(k=b;k<c;++k){if(!(k<s))return A.a(a,k)
if(a.charCodeAt(k)===58){o=B.a.ab(a,"%",b)
o=o>=b&&o<c?o:c
if(o<c){n=o+1
p=A.fY(a,B.a.C(a,"25",n)?o+3:n,c,"%25")}else p=""
A.fD(a,b,o)
return"["+B.a.n(a,b,o)+p+"]"}}return A.j4(a,b,c)},
iV(a,b,c){var s=B.a.ab(a,"%",b)
return s>=b&&s<c?s:c},
fY(a,b,c,d){var s,r,q,p,o,n,m,l,k,j,i,h=d!==""?new A.H(d):null
for(s=a.length,r=b,q=r,p=!0;r<c;){if(!(r>=0&&r<s))return A.a(a,r)
o=a.charCodeAt(r)
if(o===37){n=A.eN(a,r,!0)
m=n==null
if(m&&p){r+=3
continue}if(h==null)h=new A.H("")
l=h.a+=B.a.n(a,q,r)
if(m)n=B.a.n(a,r,r+3)
else if(n==="%")A.bb(a,r,"ZoneID should not contain % anymore")
h.a=l+n
r+=3
q=r
p=!0}else if(o<127&&(u.f.charCodeAt(o)&1)!==0){if(p&&65<=o&&90>=o){if(h==null)h=new A.H("")
if(q<r){h.a+=B.a.n(a,q,r)
q=r}p=!1}++r}else{k=1
if((o&64512)===55296&&r+1<c){m=r+1
if(!(m<s))return A.a(a,m)
j=a.charCodeAt(m)
if((j&64512)===56320){o=65536+((o&1023)<<10)+(j&1023)
k=2}}i=B.a.n(a,q,r)
if(h==null){h=new A.H("")
m=h}else m=h
m.a+=i
l=A.eM(o)
m.a+=l
r+=k
q=r}}if(h==null)return B.a.n(a,b,c)
if(q<c){i=B.a.n(a,q,c)
h.a+=i}s=h.a
return s.charCodeAt(0)==0?s:s},
j4(a,b,c){var s,r,q,p,o,n,m,l,k,j,i,h,g=u.f
for(s=a.length,r=b,q=r,p=null,o=!0;r<c;){if(!(r>=0&&r<s))return A.a(a,r)
n=a.charCodeAt(r)
if(n===37){m=A.eN(a,r,!0)
l=m==null
if(l&&o){r+=3
continue}if(p==null)p=new A.H("")
k=B.a.n(a,q,r)
if(!o)k=k.toLowerCase()
j=p.a+=k
i=3
if(l)m=B.a.n(a,r,r+3)
else if(m==="%"){m="%25"
i=1}p.a=j+m
r+=i
q=r
o=!0}else if(n<127&&(g.charCodeAt(n)&32)!==0){if(o&&65<=n&&90>=n){if(p==null)p=new A.H("")
if(q<r){p.a+=B.a.n(a,q,r)
q=r}o=!1}++r}else if(n<=93&&(g.charCodeAt(n)&1024)!==0)A.bb(a,r,"Invalid character")
else{i=1
if((n&64512)===55296&&r+1<c){l=r+1
if(!(l<s))return A.a(a,l)
h=a.charCodeAt(l)
if((h&64512)===56320){n=65536+((n&1023)<<10)+(h&1023)
i=2}}k=B.a.n(a,q,r)
if(!o)k=k.toLowerCase()
if(p==null){p=new A.H("")
l=p}else l=p
l.a+=k
j=A.eM(n)
l.a+=j
r+=i
q=r}}if(p==null)return B.a.n(a,b,c)
if(q<c){k=B.a.n(a,q,c)
if(!o)k=k.toLowerCase()
p.a+=k}s=p.a
return s.charCodeAt(0)==0?s:s},
j1(a,b,c){var s,r,q,p
if(b===c)return""
s=a.length
if(!(b<s))return A.a(a,b)
if(!A.fV(a.charCodeAt(b)))A.bb(a,b,"Scheme not starting with alphabetic character")
for(r=b,q=!1;r<c;++r){if(!(r<s))return A.a(a,r)
p=a.charCodeAt(r)
if(!(p<128&&(u.f.charCodeAt(p)&8)!==0))A.bb(a,r,"Illegal scheme character")
if(65<=p&&p<=90)q=!0}a=B.a.n(a,b,c)
return A.iU(q?a.toLowerCase():a)},
iU(a){if(a==="http")return"http"
if(a==="file")return"file"
if(a==="https")return"https"
if(a==="package")return"package"
return a},
j2(a,b,c){return A.c3(a,b,c,16,!1,!1)},
iZ(a,b,c,d,e,f){var s=e==="file",r=s||f,q=A.c3(a,b,c,128,!0,!0)
if(q.length===0){if(s)return"/"}else if(r&&!B.a.H(q,"/"))q="/"+q
return A.j3(q,e,f)},
j3(a,b,c){var s=b.length===0
if(s&&!c&&!B.a.H(a,"/")&&!B.a.H(a,"\\"))return A.j5(a,!s||c)
return A.j6(a)},
j0(a,b,c,d){return A.c3(a,b,c,256,!0,!1)},
iX(a,b,c){return A.c3(a,b,c,256,!0,!1)},
eN(a,b,c){var s,r,q,p,o,n,m=u.f,l=b+2,k=a.length
if(l>=k)return"%"
s=b+1
if(!(s>=0&&s<k))return A.a(a,s)
r=a.charCodeAt(s)
if(!(l>=0))return A.a(a,l)
q=a.charCodeAt(l)
p=A.ed(r)
o=A.ed(q)
if(p<0||o<0)return"%"
n=p*16+o
if(n<127){if(!(n>=0))return A.a(m,n)
l=(m.charCodeAt(n)&1)!==0}else l=!1
if(l)return A.aB(c&&65<=n&&90>=n?(n|32)>>>0:n)
if(r>=97||q>=97)return B.a.n(a,b,b+3).toUpperCase()
return null},
eM(a){var s,r,q,p,o,n,m,l,k="0123456789ABCDEF"
if(a<=127){s=new Uint8Array(3)
s[0]=37
r=a>>>4
if(!(r<16))return A.a(k,r)
s[1]=k.charCodeAt(r)
s[2]=k.charCodeAt(a&15)}else{if(a>2047)if(a>65535){q=240
p=4}else{q=224
p=3}else{q=192
p=2}r=3*p
s=new Uint8Array(r)
for(o=0;--p,p>=0;q=128){n=B.d.bT(a,6*p)&63|q
if(!(o<r))return A.a(s,o)
s[o]=37
m=o+1
l=n>>>4
if(!(l<16))return A.a(k,l)
if(!(m<r))return A.a(s,m)
s[m]=k.charCodeAt(l)
l=o+2
if(!(l<r))return A.a(s,l)
s[l]=k.charCodeAt(n&15)
o+=3}}return A.fz(s,0,null)},
c3(a,b,c,d,e,f){var s=A.fX(a,b,c,d,e,f)
return s==null?B.a.n(a,b,c):s},
fX(a,b,c,d,e,f){var s,r,q,p,o,n,m,l,k,j,i=null,h=u.f
for(s=!e,r=a.length,q=b,p=q,o=i;q<c;){if(!(q>=0&&q<r))return A.a(a,q)
n=a.charCodeAt(q)
if(n<127&&(h.charCodeAt(n)&d)!==0)++q
else{m=1
if(n===37){l=A.eN(a,q,!1)
if(l==null){q+=3
continue}if("%"===l)l="%25"
else m=3}else if(n===92&&f)l="/"
else if(s&&n<=93&&(h.charCodeAt(n)&1024)!==0){A.bb(a,q,"Invalid character")
m=i
l=m}else{if((n&64512)===55296){k=q+1
if(k<c){if(!(k<r))return A.a(a,k)
j=a.charCodeAt(k)
if((j&64512)===56320){n=65536+((n&1023)<<10)+(j&1023)
m=2}}}l=A.eM(n)}if(o==null){o=new A.H("")
k=o}else k=o
k.a=(k.a+=B.a.n(a,p,q))+l
if(typeof m!=="number")return A.k8(m)
q+=m
p=q}}if(o==null)return i
if(p<c){s=B.a.n(a,p,c)
o.a+=s}s=o.a
return s.charCodeAt(0)==0?s:s},
fW(a){if(B.a.H(a,"."))return!0
return B.a.bb(a,"/.")!==-1},
j6(a){var s,r,q,p,o,n,m
if(!A.fW(a))return a
s=A.j([],t.s)
for(r=a.split("/"),q=r.length,p=!1,o=0;o<q;++o){n=r[o]
if(n===".."){m=s.length
if(m!==0){if(0>=m)return A.a(s,-1)
s.pop()
if(s.length===0)B.b.k(s,"")}p=!0}else{p="."===n
if(!p)B.b.k(s,n)}}if(p)B.b.k(s,"")
return B.b.bd(s,"/")},
j5(a,b){var s,r,q,p,o,n
if(!A.fW(a))return!b?A.fU(a):a
s=A.j([],t.s)
for(r=a.split("/"),q=r.length,p=!1,o=0;o<q;++o){n=r[o]
if(".."===n){if(s.length!==0&&B.b.gaf(s)!==".."){if(0>=s.length)return A.a(s,-1)
s.pop()}else B.b.k(s,"..")
p=!0}else{p="."===n
if(!p)B.b.k(s,n.length===0&&s.length===0?"./":n)}}if(s.length===0)return"./"
if(p)B.b.k(s,"")
if(!b){if(0>=s.length)return A.a(s,0)
B.b.u(s,0,A.fU(s[0]))}return B.b.bd(s,"/")},
fU(a){var s,r,q,p=u.f,o=a.length
if(o>=2&&A.fV(a.charCodeAt(0)))for(s=1;s<o;++s){r=a.charCodeAt(s)
if(r===58)return B.a.n(a,0,s)+"%3A"+B.a.ah(a,s+1)
if(r<=127){if(!(r<128))return A.a(p,r)
q=(p.charCodeAt(r)&8)===0}else q=!0
if(q)break}return a},
iW(a,b){var s,r,q,p,o
for(s=a.length,r=0,q=0;q<2;++q){p=b+q
if(!(p<s))return A.a(a,p)
o=a.charCodeAt(p)
if(48<=o&&o<=57)r=r*16+o-48
else{o|=32
if(97<=o&&o<=102)r=r*16+o-87
else throw A.h(A.al("Invalid URL encoding",null))}}return r},
eO(a,b,c,d,e){var s,r,q,p,o=a.length,n=b
for(;;){if(!(n<c)){s=!0
break}if(!(n<o))return A.a(a,n)
r=a.charCodeAt(n)
q=!0
if(r<=127)if(r!==37)q=r===43
if(q){s=!1
break}++n}if(s)if(B.u===d)return B.a.n(a,b,c)
else p=new A.ck(B.a.n(a,b,c))
else{p=A.j([],t.t)
for(n=b;n<c;++n){if(!(n<o))return A.a(a,n)
r=a.charCodeAt(n)
if(r>127)throw A.h(A.al("Illegal percent encoding in URI",null))
if(r===37){if(n+3>o)throw A.h(A.al("Truncated URI",null))
B.b.k(p,A.iW(a,n+1))
n+=2}else if(r===43)B.b.k(p,32)
else B.b.k(p,r)}}t.L.a(p)
return B.a2.c_(p)},
fV(a){var s=a|32
return 97<=s&&s<=122},
fC(a,b,c){var s,r,q,p,o,n,m,l,k="Invalid MIME type",j=A.j([b-1],t.t)
for(s=a.length,r=b,q=-1,p=null;r<s;++r){p=a.charCodeAt(r)
if(p===44||p===59)break
if(p===47){if(q<0){q=r
continue}throw A.h(A.E(k,a,r))}}if(q<0&&r>b)throw A.h(A.E(k,a,r))
while(p!==44){B.b.k(j,r);++r
for(o=-1;r<s;++r){if(!(r>=0))return A.a(a,r)
p=a.charCodeAt(r)
if(p===61){if(o<0)o=r}else if(p===59||p===44)break}if(o>=0)B.b.k(j,o)
else{n=B.b.gaf(j)
if(p!==44||r!==n+7||!B.a.C(a,"base64",n+1))throw A.h(A.E("Expecting '='",a,r))
break}}B.b.k(j,r)
m=r+1
if((j.length&1)===1)a=B.B.cj(a,m,s)
else{l=A.fX(a,m,s,256,!0,!1)
if(l!=null)a=B.a.a0(a,m,s,l)}return new A.dq(a,j,c)},
hf(a,b,c,d,e){var s,r,q,p,o,n='\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\xe1\xe1\xe1\x01\xe1\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\xe1\xe3\xe1\xe1\x01\xe1\x01\xe1\xcd\x01\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x0e\x03\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01"\x01\xe1\x01\xe1\xac\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\xe1\xe1\xe1\x01\xe1\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\xe1\xea\xe1\xe1\x01\xe1\x01\xe1\xcd\x01\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\n\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01"\x01\xe1\x01\xe1\xac\xeb\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\xeb\xeb\xeb\x8b\xeb\xeb\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\xeb\x83\xeb\xeb\x8b\xeb\x8b\xeb\xcd\x8b\xeb\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x92\x83\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\x8b\xeb\x8b\xeb\x8b\xeb\xac\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xeb\xeb\v\xeb\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xebD\xeb\xeb\v\xeb\v\xeb\xcd\v\xeb\v\v\v\v\v\v\v\v\x12D\v\v\v\v\v\v\v\v\v\v\xeb\v\xeb\v\xeb\xac\xe5\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\xe5\xe5\xe5\x05\xe5D\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe8\x8a\xe5\xe5\x05\xe5\x05\xe5\xcd\x05\xe5\x05\x05\x05\x05\x05\x05\x05\x05\x05\x8a\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05f\x05\xe5\x05\xe5\xac\xe5\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05\xe5\xe5\xe5\x05\xe5D\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\xe5\x8a\xe5\xe5\x05\xe5\x05\xe5\xcd\x05\xe5\x05\x05\x05\x05\x05\x05\x05\x05\x05\x8a\x05\x05\x05\x05\x05\x05\x05\x05\x05\x05f\x05\xe5\x05\xe5\xac\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7D\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\x8a\xe7\xe7\xe7\xe7\xe7\xe7\xcd\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\x8a\xe7\x07\x07\x07\x07\x07\x07\x07\x07\x07\xe7\xe7\xe7\xe7\xe7\xac\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7D\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\x8a\xe7\xe7\xe7\xe7\xe7\xe7\xcd\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\xe7\x8a\x07\x07\x07\x07\x07\x07\x07\x07\x07\x07\xe7\xe7\xe7\xe7\xe7\xac\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\x05\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xeb\xeb\v\xeb\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xea\xeb\xeb\v\xeb\v\xeb\xcd\v\xeb\v\v\v\v\v\v\v\v\x10\xea\v\v\v\v\v\v\v\v\v\v\xeb\v\xeb\v\xeb\xac\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xeb\xeb\v\xeb\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xea\xeb\xeb\v\xeb\v\xeb\xcd\v\xeb\v\v\v\v\v\v\v\v\x12\n\v\v\v\v\v\v\v\v\v\v\xeb\v\xeb\v\xeb\xac\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xeb\xeb\v\xeb\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xea\xeb\xeb\v\xeb\v\xeb\xcd\v\xeb\v\v\v\v\v\v\v\v\v\n\v\v\v\v\v\v\v\v\v\v\xeb\v\xeb\v\xeb\xac\xec\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\xec\xec\xec\f\xec\xec\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\f\xec\xec\xec\xec\f\xec\f\xec\xcd\f\xec\f\f\f\f\f\f\f\f\f\xec\f\f\f\f\f\f\f\f\f\f\xec\f\xec\f\xec\f\xed\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\xed\xed\xed\r\xed\xed\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\xed\xed\xed\xed\r\xed\r\xed\xed\r\xed\r\r\r\r\r\r\r\r\r\xed\r\r\r\r\r\r\r\r\r\r\xed\r\xed\r\xed\r\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\xe1\xe1\xe1\x01\xe1\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\xe1\xea\xe1\xe1\x01\xe1\x01\xe1\xcd\x01\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x0f\xea\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01"\x01\xe1\x01\xe1\xac\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\xe1\xe1\xe1\x01\xe1\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\xe1\xe9\xe1\xe1\x01\xe1\x01\xe1\xcd\x01\xe1\x01\x01\x01\x01\x01\x01\x01\x01\x01\t\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01"\x01\xe1\x01\xe1\xac\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xeb\xeb\v\xeb\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xea\xeb\xeb\v\xeb\v\xeb\xcd\v\xeb\v\v\v\v\v\v\v\v\x11\xea\v\v\v\v\v\v\v\v\v\v\xeb\v\xeb\v\xeb\xac\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xeb\xeb\v\xeb\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xe9\xeb\xeb\v\xeb\v\xeb\xcd\v\xeb\v\v\v\v\v\v\v\v\v\t\v\v\v\v\v\v\v\v\v\v\xeb\v\xeb\v\xeb\xac\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xeb\xeb\v\xeb\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xea\xeb\xeb\v\xeb\v\xeb\xcd\v\xeb\v\v\v\v\v\v\v\v\x13\xea\v\v\v\v\v\v\v\v\v\v\xeb\v\xeb\v\xeb\xac\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xeb\xeb\v\xeb\xeb\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\v\xeb\xea\xeb\xeb\v\xeb\v\xeb\xcd\v\xeb\v\v\v\v\v\v\v\v\v\xea\v\v\v\v\v\v\v\v\v\v\xeb\v\xeb\v\xeb\xac\xf5\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\xf5\x15\xf5\x15\x15\xf5\x15\x15\x15\x15\x15\x15\x15\x15\x15\x15\xf5\xf5\xf5\xf5\xf5\xf5'
for(s=a.length,r=b;r<c;++r){if(!(r<s))return A.a(a,r)
q=a.charCodeAt(r)^96
if(q>95)q=31
p=d*96+q
if(!(p<2112))return A.a(n,p)
o=n.charCodeAt(p)
d=o&31
B.b.u(e,o>>>5,r)}return d},
dH:function dH(){},
u:function u(){},
ce:function ce(a){this.a=a},
af:function af(){},
a2:function a2(a,b,c,d){var _=this
_.a=a
_.b=b
_.c=c
_.d=d},
aY:function aY(a,b,c,d,e,f){var _=this
_.e=a
_.f=b
_.a=c
_.b=d
_.c=e
_.d=f},
cr:function cr(a,b,c,d,e){var _=this
_.f=a
_.a=b
_.b=c
_.c=d
_.d=e},
bM:function bM(a){this.a=a},
cG:function cG(a){this.a=a},
bJ:function bJ(a){this.a=a},
cl:function cl(a){this.a=a},
cy:function cy(){},
bI:function bI(){},
dJ:function dJ(a){this.a=a},
a9:function a9(a,b,c){this.a=a
this.b=b
this.c=c},
p:function p(){},
Q:function Q(){},
q:function q(){},
cV:function cV(){},
dk:function dk(){this.b=this.a=0},
H:function H(a){this.a=a},
ds:function ds(a){this.a=a},
dr:function dr(a){this.a=a},
c2:function c2(a,b,c,d,e,f,g){var _=this
_.a=a
_.b=b
_.c=c
_.d=d
_.e=e
_.f=f
_.r=g
_.z=_.y=_.w=$},
dq:function dq(a,b,c){this.a=a
this.b=b
this.c=c},
cU:function cU(a,b,c,d,e,f,g,h){var _=this
_.a=a
_.b=b
_.c=c
_.d=d
_.e=e
_.f=f
_.r=g
_.w=h
_.x=null},
cP:function cP(a,b,c,d,e,f,g){var _=this
_.a=a
_.b=b
_.c=c
_.d=d
_.e=e
_.f=f
_.r=g
_.z=_.y=_.w=$},
ib(a,b,c,d){var s=new Option(a,b,c,!1)
s.toString
return s},
ai(a,b,c,d,e){var s=A.hh(new A.dI(c),t.z)
if(s!=null)J.hQ(a,b,t.B.a(s),!1)
return new A.cR(a,b,s,!1,e.i("cR<0>"))},
h4(a){var s,r="postMessage" in a
r.toString
if(r){s=A.iA(a)
return s}else return t.ch.a(a)},
iA(a){var s=window
s.toString
if(a===s)return t.ci.a(a)
else return new A.cO()},
hh(a,b){var s=$.A
if(s===B.j)return a
return s.bY(a,b)},
f:function f(){},
cc:function cc(){},
cd:function cd(){},
aw:function aw(){},
bl:function bl(){},
a3:function a3(){},
aQ:function aQ(){},
d2:function d2(){},
cn:function cn(){},
bo:function bo(){},
B:function B(){},
c:function c(){},
v:function v(){},
cp:function cp(){},
bq:function bq(){},
aV:function aV(){},
P:function P(){},
M:function M(){},
aC:function aC(){},
a1:function a1(){},
b3:function b3(){},
bP:function bP(){},
ex:function ex(a,b){this.a=a
this.$ti=b},
bQ:function bQ(a,b,c,d){var _=this
_.a=a
_.b=b
_.c=c
_.$ti=d},
ah:function ah(a,b,c,d){var _=this
_.a=a
_.b=b
_.c=c
_.$ti=d},
cR:function cR(a,b,c,d,e){var _=this
_.b=a
_.c=b
_.d=c
_.e=d
_.$ti=e},
dI:function dI(a){this.a=a},
cO:function cO(){},
cN:function cN(){},
cL:function cL(){},
ii(a){var s=new A.bV()
s.aG(a)
return s},
bV:function bV(){this.b=this.a=0},
e:function e(){},
bU:function bU(a){var _=this
_.a=a
_.d=_.c=_.b=-1
_.e=0
_.f=null
_.r=!1},
d3:function d3(a,b){this.a=a
this.b=b
this.c=-1},
d4:function d4(a,b,c){this.a=a
this.b=b
this.c=c},
f3(a,b,c,d){return(a|b<<8|c<<16|d<<24)>>>0},
fF(a5,a6,a7,a8,a9){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2,a3=a5.d,a4=a3.length
if(a4===0)return new A.b5(B.c,A.j([],t.j))
switch(a5.a.a){case 0:s=a6.b.l(a5.c).j(0,a6.a)
if(0>=a4)return A.a(a3,0)
r=a8.b.l(a3[0].a).j(0,a8.a)
q=s.X(r)>1e-24?r.m(0,s).gZ():B.z
p=s.j(0,q.t(0,a7))
o=r.m(0,q.t(0,a9))
a3=A.j([p.j(0,o).t(0,0.5)],t.j)
o.m(0,p).G(q)
return new A.b5(q,a3)
case 1:a4=a6.b
q=a4.l(a5.b)
n=a4.l(a5.c).j(0,a6.a)
m=A.j([],t.j)
l=A.j([],t.w)
for(a4=a3.length,k=a8.b,j=a8.a,i=j.a,j=j.b,h=n.a,g=n.b,f=q.a,e=q.b,d=f*a9,c=e*a9,b=0;b<a3.length;a3.length===a4||(0,A.w)(a3),++b){a=k.l(a3[b].a)
a0=a.a+i
a=a.b+j
a1=a7-((a0-h)*f+(a-g)*e)
a2=a0+f*a1
a1=a+e*a1
a0-=d
a-=c
B.b.k(m,new A.b((a2+a0)*0.5,(a1+a)*0.5))
B.b.k(l,(a0-a2)*f+(a-a1)*e)}return new A.b5(q,m)
case 2:a4=a8.b
q=a4.l(a5.b)
n=a4.l(a5.c).j(0,a8.a)
m=A.j([],t.j)
l=A.j([],t.w)
for(a4=a3.length,k=a6.b,j=a6.a,i=j.a,j=j.b,h=n.a,g=n.b,f=q.a,e=q.b,d=f*a7,c=e*a7,b=0;b<a3.length;a3.length===a4||(0,A.w)(a3),++b){a=k.l(a3[b].a)
a0=a.a+i
a=a.b+j
a1=a9-((a0-h)*f+(a-g)*e)
a2=a0+f*a1
a1=a+e*a1
a0-=d
a-=c
B.b.k(m,new A.b((a0+a2)*0.5,(a+a1)*0.5))
B.b.k(l,(a0-a2)*f+(a-a1)*e)}return new A.b5(new A.b(-f,-e),m)}},
jW(a,b,c,d){var s,r,q,p,o=null
A:{s=a instanceof A.C
r=!1
if(s){r=c instanceof A.C
q=a
p=c}else{q=o
p=q}if(r){r=s?p:c
r=A.jX(q,b,t.O.a(r),d)
break A}r=!1
if(a instanceof A.a_){if(s)r=p
else{r=c
p=r
s=!0}r=r instanceof A.C
q=a}else q=o
if(r){r=s?p:c
r=A.jY(q,b,t.O.a(r),d)
break A}r=!1
if(a instanceof A.a_){if(s)r=p
else{r=c
p=r
s=!0}r=r instanceof A.a_
q=a}else q=o
if(r){r=s?p:c
r=A.jZ(q,b,t.J.a(r),d)
break A}r=!1
if(a instanceof A.C){if(s)r=p
else{r=c
p=r
s=!0}r=r instanceof A.a_}else a=o
if(r){r=s?p:c
t.J.a(r)
r=A.l(A.fx("circle-vs-polygon must be ordered polygon first (got "+A.o(a)+", "+r.h(0)+")"))}else r=o}return r},
jX(a,b,c,d){var s=a.a+c.a
if(b.b.l(B.c).j(0,b.a).X(d.b.l(B.c).j(0,d.a))>s*s)return B.i
return new A.ad(B.w,B.c,B.c,A.j([new A.aW(B.c,0)],t.k))},
jY(a1,a2,a3,a4){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d=a2.b.R(a4.b.l(B.c).j(0,a4.a).m(0,a2.a)),c=a1.d+a3.a,b=a1.a,a=a1.b,a0=b.length
for(s=a.length,r=d.a,q=d.b,p=0,o=-17976931348623157e292,n=0;n<a0;++n){if(!(n<s))return A.a(a,n)
m=a[n]
l=b[n]
k=m.a*(r-l.a)+m.b*(q-l.b)
if(k>c)return B.i
if(k>o){o=k
p=n}}if(!(p>=0&&p<a0))return A.a(b,p)
j=b[p]
i=b[(p+1)%a0]
h=A.j([new A.aW(B.c,0)],t.k)
if(o<1e-12){if(!(p<a.length))return A.a(a,p)
return new A.ad(B.l,a[p],j.j(0,i).t(0,0.5),h)}g=d.m(0,j).G(i.m(0,j))
f=d.m(0,i).G(j.m(0,i))
if(g<=0){if(d.X(j)>c*c)return B.i
return new A.ad(B.l,d.m(0,j).gZ(),j,h)}else if(f<=0){if(d.X(i)>c*c)return B.i
return new A.ad(B.l,d.m(0,i).gZ(),i,h)}else{e=j.j(0,i).t(0,0.5)
s=d.m(0,e)
if(!(p<a.length))return A.a(a,p)
r=a[p]
if(s.G(r)>c)return B.i
return new A.ad(B.l,r,e,h)}},
h6(a2,a3,a4,a5){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c=a5.b,b=c.R(a3.a.m(0,a5.a)),a=a3.b,a0=c.b,a1=a.a
c=c.a
a=a.b
a1=new A.D(a0*a1-c*a,a0*a+c*a1)
for(c=a2.a,a=c.length,a0=a4.a,s=a0.length,r=a2.b,q=r.length,p=b.a,b=b.b,o=0,n=-17976931348623157e292,m=0;m<a;++m){if(!(m<q))return A.a(r,m)
l=a1.l(r[m])
k=a1.l(c[m])
j=k.a+p
k=k.b+b
for(i=l.a,h=l.b,g=17976931348623157e292,f=0;f<s;++f){e=a0[f]
d=i*(e.a-j)+h*(e.b-k)
if(d<g)g=d}if(g>n){n=g
o=m}}return new A.bW(o,n)},
jp(a,b,c,d,e){var s,r,q,p,o,n,m,l,k,j,i=e.b,h=a.b
if(!(c<h.length))return A.a(h,c)
s=i.R(b.b.l(h[c]))
for(h=d.b,r=h.length,q=s.a,p=s.b,o=0,n=17976931348623157e292,m=0;m<r;++m){l=h[m]
k=q*l.a+p*l.b
if(k<n){n=k
o=m}}h=d.a
r=h.length
j=(o+1)%r
if(!(o>=0&&o<r))return A.a(h,o)
r=e.a
return A.j([new A.b6(i.l(h[o]).j(0,r),A.f3(c,o,1,0)),new A.b6(i.l(h[j]).j(0,r),A.f3(c,j,1,0))],t.W)},
h3(a,b,c,d){var s,r,q,p,o=A.j([],t.W),n=a.length
if(0>=n)return A.a(a,0)
s=a[0]
r=b.G(s.a)-c
if(1>=n)return A.a(a,1)
q=b.G(a[1].a)-c
if(r<=0)B.b.k(o,s)
if(q<=0){if(1>=a.length)return A.a(a,1)
B.b.k(o,a[1])}if(r*q<0){n=a.length
if(0>=n)return A.a(a,0)
s=a[0]
p=s.a
if(1>=n)return A.a(a,1)
B.b.k(o,new A.b6(p.j(0,a[1].a.m(0,p).t(0,r/(r-q))),A.f3(d,s.b>>>8&255,0,1)))}return o},
jZ(b6,b7,b8,b9){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,b0,b1,b2,b3=b6.d+b8.d,b4=A.h6(b6,b7,b8,b9),b5=b4.b
if(b5>b3)return B.i
s=A.h6(b8,b9,b6,b7)
r=s.b
if(r>b3)return B.i
if(r>b5+0.0005){q=[b8,b6,b9,b7,s.a,!0]
p=q[0]
o=q[1]
n=q[2]
m=q[3]
l=q[4]
k=q[5]}else{q=[b6,b8,b7,b9,b4.a,!1]
p=q[0]
o=q[1]
n=q[2]
m=q[3]
l=q[4]
k=q[5]}j=A.jp(p,n,l,o,m)
q=p.a
i=q.length
h=(l+1)%i
if(!(l<i))return A.a(q,l)
g=q[l]
f=q[h]
e=f.m(0,g).gZ()
d=e.b4(1)
c=g.j(0,f).t(0,0.5)
q=n.b
b=q.l(e)
a=b.b4(1)
a0=n.a
g=q.l(g).j(0,a0)
f=q.l(f).j(0,a0)
a1=a.G(g)
a0=b.G(g)
q=b.G(f)
a2=A.h3(j,new A.b(-b.a,-b.b),-a0+b3,l)
if(a2.length<2)return B.i
a3=A.h3(a2,b,q+b3,h)
if(a3.length<2)return B.i
a4=A.j([],t.k)
for(q=a3.length,a0=a.a,a5=a.b,a6=m.b,a7=m.a,a8=a7.a,a7=a7.b,a9=0;a9<a3.length;a3.length===q||(0,A.w)(a3),++a9){b0=a3[a9]
b1=b0.a
b2=b1.a
b1=b1.b
if(a0*b2+a5*b1-a1<=b3){b1=a6.R(new A.b(b2-a8,b1-a7))
b2=b0.b
B.b.k(a4,new A.aW(b1,k?(b2>>>8&255|(b2&255)<<8|(b2>>>24&255)<<16|(b2>>>16&255)<<24)>>>0:b2))}}return new A.ad(k?B.Q:B.l,d,c,a4)},
bx:function bx(a,b){this.a=a
this.b=b},
aW:function aW(a,b){var _=this
_.a=a
_.b=b
_.d=_.c=0},
ad:function ad(a,b,c,d){var _=this
_.a=a
_.b=b
_.c=c
_.d=d},
b5:function b5(a,b){this.a=a
this.b=b},
b6:function b6(a,b){this.a=a
this.b=b},
eY(a,b){return new A.b(-a*b.b,a*b.a)},
b:function b(a,b){this.a=a
this.b=b},
D:function D(a,b){this.a=a
this.b=b},
aE:function aE(a,b){this.a=a
this.b=b},
ar:function ar(a,b,c,d){var _=this
_.a=a
_.b=b
_.c=c
_.d=d},
a7:function a7(a,b,c,d){var _=this
_.a=a
_.b=b
_.c=c
_.d=d},
dd(a,b){var s,r,q,p,o=A.k1(a),n=o.length
if(n<3)throw A.h(A.al("degenerate polygon (hull has "+n+" points)",null))
if(n>8)throw A.h(A.al("too many vertices ("+n+")",null))
s=A.j([],t.j)
for(r=0;n=o.length,r<n;r=q){q=r+1
n=o[q%n]
p=o[r]
B.b.k(s,new A.b(n.b-p.b,-(n.a-p.a)).gZ())}A.ic(o)
return new A.a_(o,s,b)},
R(a,b,c){var s=Math.sin(c),r=Math.cos(c),q=-a,p=-b,o=t.ad,n=A.eA(new A.bA(A.j([new A.b(q,p),new A.b(a,p),new A.b(a,b),new A.b(q,b)],t.j),t.fe.a(new A.de(new A.D(s,r),B.c)),o),o.i("V.E"))
return A.dd(n,0.01)},
eC(a,b){var s,r,q=A.j([],t.j)
for(s=0;s<a;++s){r=6.283185307179586*s/a
q.push(new A.b(b*Math.cos(r),b*Math.sin(r)))}return A.dd(q,0.01)},
ic(a){var s,r,q,p,o,n,m,l,k,j,i,h,g=a.length
if(0>=g)return A.a(a,0)
s=a[0]
for(--g,r=s.a,q=s.b,p=B.c,o=0,n=1;n<g;){m=a[n]
l=m.a-r
m=m.b-q;++n
k=a[n]
j=k.a-r
k=k.b-q
i=0.5*(l*k-m*j)
o+=i
h=i/3
p=new A.b(p.a+(l+j)*h,p.b+(m+k)*h)}return s.j(0,p.t(0,1/o))},
k1(a){var s,r,q,p,o,n,m,l,k=t.j,j=A.j([],k)
for(s=a.length,r=0;r<a.length;a.length===s||(0,A.w)(a),++r){q=a[r]
if(B.b.c8(j,new A.e6(q)))B.b.k(j,q)}if(j.length<3)return j
B.b.bv(j,new A.e7())
p=new A.e8()
o=A.j([],k)
n=A.j([],k)
for(k=j.length,r=0;r<j.length;j.length===k||(0,A.w)(j),++r){q=j[r]
for(;;){s=o.length
if(s>=2){s=p.$3(o[s-2],B.b.gaf(o),q)
if(typeof s!=="number")return s.br()
s=s<=1e-12}else s=!1
if(!s)break
if(0>=o.length)return A.a(o,-1)
o.pop()}B.b.k(o,q)}for(k=t.fv,s=new A.bF(j,k),s=new A.ac(s,s.gq(0),k.i("ac<V.E>")),k=k.i("V.E");s.A();){m=s.d
if(m==null)m=k.a(m)
for(;;){l=n.length
if(l>=2){l=p.$3(n[l-2],B.b.gaf(n),m)
if(typeof l!=="number")return l.br()
l=l<=1e-12}else l=!1
if(!l)break
if(0>=n.length)return A.a(n,-1)
n.pop()}B.b.k(n,m)}if(0>=o.length)return A.a(o,-1)
o.pop()
if(0>=n.length)return A.a(n,-1)
n.pop()
k=A.eA(o,t.a)
B.b.bW(k,n)
return k},
cw:function cw(a,b,c){this.a=a
this.b=b
this.c=c},
bH:function bH(){},
C:function C(a){this.a=a},
a_:function a_(a,b,c){this.a=a
this.b=b
this.d=c},
de:function de(a,b){this.a=a
this.b=b},
e6:function e6(a){this.a=a},
e7:function e7(){},
e8:function e8(){},
ja(a){var s,r,q,p=A.j([],t.en)
for(s=a.c.d,r=s.length,q=0;q<s.length;s.length===r||(0,A.w)(s),++q)p.push(new A.cX(B.c,B.c))
return new A.aG(a,a.a,a.b,p,B.c,B.n,B.n,a.c.d.length)},
iy(a,b,c,d){var s,r,q=A.j([],t.dU)
for(s=a.length,r=0;r<a.length;a.length===s||(0,A.w)(a),++r)q.push(A.ja(a[r]))
return new A.dE(q,!0,!0)},
iz(a,b,c,d,e,f){var s,r,q,p,o,n
switch(a.a.a){case 0:s=c.b.l(a.c).j(0,c.a)
r=a.d
if(0>=r.length)return A.a(r,0)
q=e.b.l(r[0].a).j(0,e.a)
p=q.m(0,s).gZ()
if(p.gY()===0)p=B.z
return new A.X(p,s.j(0,q).t(0,0.5),q.m(0,s).G(p)-d-f)
case 1:r=c.b
p=r.l(a.b)
o=r.l(a.c).j(0,c.a)
r=a.d
if(!(b<r.length))return A.a(r,b)
n=e.b.l(r[b].a).j(0,e.a)
return new A.X(p,n,n.m(0,o).G(p)-d-f)
case 2:r=e.b
p=r.l(a.b)
o=r.l(a.c).j(0,e.a)
r=a.d
if(!(b<r.length))return A.a(r,b)
n=c.b.l(r[b].a).j(0,c.a)
return new A.X(new A.b(-p.a,-p.b),n,n.m(0,o).G(p)-d-f)}},
eG(a,b,c,d,e,f){var s,r=a.db
r=r.b.R(c.m(0,r.a))
s=b.db
return new A.aZ(r,s.b.R(c.m(0,s.a)),d,f,e,B.c,B.c,B.c,B.n,a,b,!1)},
fk(a,b){return new A.ax(a,b,B.i,Math.sqrt(a.e*b.e),Math.max(a.f,b.f))},
fG(a,b){var s=a.b,r=b.b
return s<r?s*1048576+r:r*1048576+s},
cX:function cX(a,b){var _=this
_.a=a
_.b=b
_.r=_.f=_.e=_.d=_.c=0},
aG:function aG(a,b,c,d,e,f,g,h){var _=this
_.a=a
_.b=b
_.c=c
_.d=d
_.e=e
_.f=f
_.r=g
_.w=h},
dE:function dE(a,b,c){this.a=a
this.c=b
this.d=c},
dF:function dF(){},
dG:function dG(a,b,c,d,e,f,g){var _=this
_.a=a
_.b=b
_.c=c
_.d=d
_.e=e
_.f=f
_.r=g},
az:function az(){},
aZ:function aZ(a,b,c,d,e,f,g,h,i,j,k,l){var _=this
_.d=a
_.e=b
_.f=c
_.r=d
_.w=e
_.x=f
_.y=0
_.z=g
_.Q=h
_.as=i
_.at=0
_.a=j
_.b=k
_.c=l},
aX:function aX(a,b,c,d,e,f,g,h,i,j){var _=this
_.d=a
_.e=b
_.f=c
_.x=d
_.y=e
_.z=f
_.Q=g
_.as=0
_.a=h
_.b=i
_.c=j},
ch:function ch(a,b){this.a=a
this.b=b},
av:function av(a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q){var _=this
_.b=a
_.c=b
_.d=c
_.e=d
_.f=e
_.r=f
_.w=g
_.x=h
_.y=i
_.z=j
_.ay=_.ax=_.at=_.as=_.Q=$
_.ch=k
_.CW=l
_.cx=m
_.cy=n
_.db=o
_.dx=p
_.dy=0
_.fr=-1
_.fx=q},
ax:function ax(a,b,c,d,e){var _=this
_.a=a
_.b=b
_.c=c
_.d=d
_.e=e
_.f=0},
dj:function dj(){var _=this
_.f=_.e=_.d=_.c=_.b=0},
b4:function b4(a,b,c,d,e){var _=this
_.b=a
_.c=b
_.d=c
_.e=d
_.f=0
_.y=e},
dw:function dw(a,b,c){this.a=a
this.b=b
this.c=c},
dv:function dv(a,b){this.a=a
this.b=b},
dx:function dx(a,b,c){this.a=a
this.b=b
this.c=c},
f1(a){var s,r,q
$.es=a
$.J.b=new A.b4(A.j([],t.e),A.j([],t.q),A.fq(t.S,t.f),new A.d3(A.j([],t.cm),A.j([],t.t)),new A.dj())
s=$.d0.F(0,a)
s.toString
r=$.J.p()
q=new A.bV()
q.aG(1)
s.$2(r,q)
$.e3.b=$.J.p().I(new A.C(0.01),B.a3,B.e)
$.c8=null
B.Z.scv(t.c.a(document.querySelector("#scene")),a)
A:{if("motor car"===a){s=B.X
break A}if("ball pit"===a){s=B.T
break A}if("bridge"===a){s=B.V
break A}if("dominoes"===a){s=B.W
break A}s=B.U
break A}r=$.I.p().width
r.toString
$.a6=s.a*r/1280
$.cY=s.b
$.eW=s.c},
hw(){var s,r,q,p=window.devicePixelRatio
p.toString
s=window.innerWidth
s.toString
r=window.innerHeight
r.toString
q=r-56
B.v.scz($.I.p(),B.h.bm(s*p))
B.v.sa3($.I.p(),B.h.bm(q*p))
p=$.I.p().style
p.width=""+s+"px"
p=$.I.p().style
p.height=""+q+"px"
A.f1($.es)},
k_(a){if(a.c===B.e)return"#3d405b"
return B.P[B.d.W(a.b,7)]},
k3(){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2=$.I.p().width
a2.toString
s=$.I.p().height
s.toString
$.d.p().setTransform(1,0,0,1,0,0)
r=$.d.p().createLinearGradient(0,0,0,s)
r.addColorStop(0,"#fdf6e3")
r.addColorStop(1,"#efe6cf")
B.k.saa($.d.p(),r)
$.d.p().fillRect(0,0,a2,s)
q=$.d.p()
p=$.a6
q.setTransform(p,0,0,-p,a2/2-$.cY*p,s/2+$.eW*p)
$.d.p().lineWidth=1.5/$.a6
$.d.p().lineJoin="round"
for(a2=$.J.p().b,s=a2.length,o=0;o<a2.length;a2.length===s||(0,A.w)(a2),++o){n=a2[o]
q=$.e3.b
if(q===$.e3)A.l(A.m(""))
if(n===q)continue
m=n.db
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.beginPath()
l=n.d
A:{if(l instanceof A.a_){k=l.a
if(0>=k.length)return A.a(k,0)
q=m.b
p=q.l(k[0])
j=m.a
i=j.a
j=j.b
h=$.d.b
if(h===$.d)A.l(A.m(""))
h.moveTo(p.a+i,p.b+j)
for(g=1;g<k.length;++g){p=q.l(k[g])
h=$.d.b
if(h===$.d)A.l(A.m(""))
h.lineTo(p.a+i,p.b+j)}q=$.d.b
if(q===$.d)A.l(A.m(""))
q.closePath()
break A}if(l instanceof A.C){q=m.b.l(B.c)
p=m.a
j=$.d.b
if(j===$.d)A.l(A.m(""))
j.arc(q.a+p.a,q.b+p.b,l.a,0,6.283185307179586,!1)}}q=$.d.b
if(q===$.d)A.l(A.m(""))
B.k.saa(q,A.k_(n))
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.globalAlpha=n.c===B.e?1:0.88
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.fill()
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.globalAlpha=1
q=$.d.b
if(q===$.d)A.l(A.m(""))
B.k.sag(q,"#1d1d1d")
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.stroke()
if(l instanceof A.C){q=m.b
p=q.l(B.c)
j=m.a
i=j.a
j=j.b
q=q.l(new A.b(0+l.a,0))
h=$.d.b
if(h===$.d)A.l(A.m(""))
h.beginPath()
h=$.d.b
if(h===$.d)A.l(A.m(""))
h.moveTo(p.a+i,p.b+j)
p=$.d.b
if(p===$.d)A.l(A.m(""))
p.lineTo(q.a+i,q.b+j)
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.stroke()}}for(a2=$.J.p().c,s=a2.length,o=0;o<a2.length;a2.length===s||(0,A.w)(a2),++o){f=a2[o]
if(f instanceof A.aZ){q=f.a.db
p=q.b.l(f.d)
q=q.a
j=$.d.b
if(j===$.d)A.l(A.m(""))
j.beginPath()
j=$.d.b
if(j===$.d)A.l(A.m(""))
j.arc(p.a+q.a,p.b+q.b,4/$.a6,0,6.283185307179586,!1)
q=$.d.b
if(q===$.d)A.l(A.m(""))
B.k.saa(q,"#fdf6e3")
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.fill()
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.stroke()}else if(f instanceof A.aX){q=f.b.db
p=q.b.l(f.d)
q=q.a
j=$.d.b
if(j===$.d)A.l(A.m(""))
j.beginPath()
j=$.d.b
if(j===$.d)A.l(A.m(""))
j.moveTo(p.a+q.a,p.b+q.b)
q=$.d.b
if(q===$.d)A.l(A.m(""))
p=f.e
q.lineTo(p.a,p.b)
q=$.d.b
if(q===$.d)A.l(A.m(""))
B.k.sag(q,"#e4572e")
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.lineWidth=3/$.a6
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.stroke()
q=$.d.b
if(q===$.d)A.l(A.m(""))
q.lineWidth=1.5/$.a6}}if($.et)for(a2=$.J.p().d,a2=new A.ab(a2,a2.r,a2.e,A.N(a2).i("ab<2>"));a2.A();){s=a2.d
q=s.c
if(q.d.length<=0)continue
p=s.a
j=p.db
p=p.d.gV()
i=s.b
e=A.fF(q,j,p,i.db,i.d.gV())
for(q=e.b,p=e.a,j=p.a,p=p.b,g=0;g<q.length;++g){d=q[g]
i=s.c.d
if(!(g<i.length))return A.a(i,g)
c=Math.min(0.05+i[g].c*0.5,1.5)
i=$.d.b
if(i===$.d)A.l(A.m(""))
i.beginPath()
i=$.d.b
if(i===$.d)A.l(A.m(""))
h=d.a
b=d.b
i.moveTo(h,b)
i=$.d.b
if(i===$.d)A.l(A.m(""))
i.lineTo(h+j*c,b+p*c)
i=$.d.b
if(i===$.d)A.l(A.m(""))
B.k.sag(i,"#d00000")
i=$.d.b
if(i===$.d)A.l(A.m(""))
i.lineWidth=2/$.a6
i=$.d.b
if(i===$.d)A.l(A.m(""))
i.stroke()
i=$.d.b
if(i===$.d)A.l(A.m(""))
i.lineWidth=1.5/$.a6
i=$.d.b
if(i===$.d)A.l(A.m(""))
B.k.saa(i,"#d00000")
i=$.d.b
if(i===$.d)A.l(A.m(""))
a=$.a6
a0=2.5/a
a=5/a
i.fillRect(h-a0,b-a0,a,a)}}$.d.p().setTransform(1,0,0,1,0,0)
a1=$.J.p().y
a2=document.querySelector("#stats")
if(a2==null)a2=t.h.a(a2)
J.fb(a2,""+($.J.p().b.length-1)+" bodies \xb7 "+a1.b+" contacts \xb7 "+a1.c+" points \xb7 tree height "+a1.d+" \xb7 "+B.h.aC($.f6,2)+" ms/step")},
ho(){var s,r,q,p,o
for(s=$.J.p().b,r=s.length,q=0;q<r;++q){p=s[q]
if(p.z==="chassis"){o=$.cY
$.cY=o+(p.ch.a+4-o)*0.08}}},
ku(a){var s,r
A.eP(a)
A.ho()
if(!$.f4){s=new A.dk()
$.f8()
r=$.eE.$0()
s.a=r
s.b=null
$.J.p().aF(0,0.016666666666666666)
$.f6=$.f6*0.9+s.gc7()/1000*0.1}A.k3()
r=window
r.toString
B.A.bl(r,A.hs())},
hn(a){var s,r,q,p,o,n,m,l,k=window.devicePixelRatio
k.toString
s=$.I.p().getBoundingClientRect()
s.toString
r=a.clientX
r.toString
q=a.clientY
q.toString
p=s.left
p.toString
s=s.top
s.toString
o=$.I.p().width
o.toString
n=$.a6
m=$.cY
l=$.I.p().height
l.toString
return new A.b(((r-p)*k-o/2)/n+m,(l/2-(q-s)*k)/$.a6+$.eW)},
ks(a){var s,r=$.hP(),q=r.a4(3)
A:{if(0===q){s=new A.C(0.3+r.B()*0.5)
break A}if(1===q){s=A.R(0.3+r.B()*0.6,0.3+r.B()*0.6,0)
break A}s=A.eC(3+r.a4(6),0.4+r.B()*0.5)
break A}$.J.p().c3(s,r.B()*6,1+r.B()*2,a)},
kf(){var s,r,q,p,o,n,m="#contacts",l=document
$.I.b=t.D.a(l.querySelector("#view"))
s=$.I.p().getContext("2d")
s.toString
$.d.b=s
r=t.c.a(l.querySelector("#scene"))
for(s=new A.aA($.d0,$.d0.r,$.d0.e,A.N($.d0).i("aA<1>"));s.A();){q=s.d
r.appendChild(A.ib(q,q,null,!1)).toString}s=t.a_.a(window.location).href
s.toString
p=A.it(s).gbk()
s=p.F(0,"scene")
$.es=s==null?"pyramid":s
$.et=p.S("contacts")
B.K.sbZ(t.u.a(l.querySelector(m)),$.et)
s=t.E
A.ai(r,"change",s.i("~(1)?").a(new A.ej(r)),!1,s.c)
s=l.querySelector("#reset")
s.toString
s=J.fa(s)
q=s.$ti
A.ai(s.a,s.b,q.i("~(1)?").a(new A.ek()),!1,q.c)
q=l.querySelector("#pause")
q.toString
q=J.fa(q)
s=q.$ti
A.ai(q.a,q.b,s.i("~(1)?").a(new A.el()),!1,s.c)
l=l.querySelector(m)
l.toString
l=J.hS(l)
s=l.$ti
A.ai(l.a,l.b,s.i("~(1)?").a(new A.em()),!1,s.c)
s=t.C
l=s.i("~(1)?")
s=s.c
A.ai($.I.p(),"mousedown",l.a(new A.en()),!1,s)
A.ai($.I.p(),"mousemove",l.a(new A.eo()),!1,s)
q=$.I.p()
l=l.a(new A.eq())
A.ai(q,"mouseup",l,!1,s)
A.ai($.I.p(),"mouseleave",l,!1,s)
s=window
s.toString
A.ai(s,"resize",t.fi.a(new A.ep()),!1,t.z)
A.hw()
s=p.F(0,"warm")
o=A.eD(s==null?"":s,null)
if(o==null)o=0
for(n=0;n<o;++n){l=$.J.b
if(l===$.J)A.l(A.m(""))
l.aF(0,0.016666666666666666)
A.ho()}l=window
l.toString
B.A.bl(l,A.hs())},
ej:function ej(a){this.a=a},
ek:function ek(){},
el:function el(){},
em:function em(){},
en:function en(){},
ei:function ei(){},
eo:function eo(){},
eq:function eq(){},
ep:function ep(){},
f5(a,b,c,d){var s,r,q,p,o,n,m=c/2,l=A.j([],t.e)
for(s=(b-1)/2,r=m-0.01,q=0;q<b;++q)for(p=q*c,o=p/2,p=m+p,n=q;n<b;++n)B.b.k(l,a.c2(A.R(r,r,0),0.6,new A.b(d+(n-s)*c-o,p)))
return l},
km(a,b){a.I(A.R(40,1,0),B.m,B.e)
A.f5(a,20,0.9,0)},
kl(a,b){var s,r
a.I(A.R(40,1,0),B.m,B.e)
for(s=0;s<26;++s){r=a.aq(A.R(0.1,1,0),2,0.3,new A.b(-15+s,1))
if(s===0)r.cy=-1.4}A.f5(a,8,0.8,15)},
kj(a,b){var s,r,q,p,o,n=a.I(A.R(40,1,0),B.m,B.e)
a.I(A.R(0.6,3,0),new A.b(-15.6,3),B.e)
a.I(A.R(0.6,3,0),new A.b(15.6,3),B.e)
for(s=t.Y,r=n,q=0;q<30;++q,r=p){p=a.aq(A.R(0.5,0.125,0),20,0.6,new A.b(-14.5+q,6))
a.a9(A.eG(r,p,new A.b(-15+q,6),!1,0,0),s)}a.a9(A.eG(r,n,new A.b(15,6),!1,0,0),s)
for(q=0;q<12;++q){s=b.B()
o=(q&1)===0?A.eC(3+b.a4(5),0.4+b.B()*0.4):new A.C(0.3+b.B()*0.4)
a.c1(o,b.B()*6,new A.b(-10+s*20,9+q*1.2))}},
ki(a,b){var s,r,q,p,o,n,m
a.I(A.R(40,1,0),B.m,B.e)
a.I(A.R(0.3,9,0.35),B.aa,B.e)
a.I(A.R(0.3,9,-0.35),B.a4,B.e)
for(s=0;s<220;++s){r=b.B()
q=b.B()
p=b.a4(3)
A:{if(0===p){o=new A.C(0.25+b.B()*0.35)
break A}if(1===p){o=A.R(0.2+b.B()*0.4,0.2+b.B()*0.4,0)
break A}o=A.eC(3+b.a4(6),0.3+b.B()*0.35)
break A}n=b.B()
m=p===0?0.3:0
a.c5(o,n*6.28,0.5,new A.b(-12+r*24,4+q*30),m)}},
kk(a,b){var s,r,q,p,o,n,m=a.I(A.R(60,1,0),B.m,B.e)
for(s=t.j,r=0;r<6;++r)a.I(A.dd(A.j([B.ad,B.a8,new A.b(0,0.4+B.d.W(r,3)*0.35)],s),0.01),new A.b(-27+r*5.5,0),B.e)
q=a.c4(A.dd(A.j([B.a5,B.ac,B.a7,B.a9,B.a6],s),0.01),1.5,B.ab,"chassis")
for(s=[-1,1],p=t.Y,o=0;o<2;++o){n=a.aq(new A.C(0.55),1,0.95,new A.b(-34+s[o],1.3))
a.a9(A.eG(q,n,n.ch,!0,60,-14),p)}A.f5(a,6,0.7,6)
for(r=0;r<25;++r)a.c0(new A.C(0.25),new A.b(14+B.d.W(r,5)*0.55,0.3+B.d.L(r,5)*0.55))
m.z="ground"}},B={}
var w=[A,J,B]
var $={}
A.ey.prototype={}
J.br.prototype={
J(a,b){return a===b},
gv(a){return A.cA(a)},
h(a){return"Instance of '"+A.cB(a)+"'"},
gO(a){return A.aI(A.eR(this))}}
J.ct.prototype={
h(a){return String(a)},
gv(a){return a?519018:218159},
gO(a){return A.aI(t.y)},
$iS:1,
$iU:1}
J.bt.prototype={
J(a,b){return null==b},
h(a){return"null"},
gv(a){return 0},
$iS:1}
J.F.prototype={$in:1}
J.aq.prototype={
gv(a){return 0},
h(a){return String(a)}}
J.cz.prototype={}
J.bL.prototype={}
J.aa.prototype={
h(a){var s=a[$.hz()]
if(s==null)return this.by(a)
return"JavaScript function for "+J.cb(s)},
$iay:1}
J.aT.prototype={
gv(a){return 0},
h(a){return String(a)}}
J.aU.prototype={
gv(a){return 0},
h(a){return String(a)}}
J.t.prototype={
k(a,b){A.a5(a).c.a(b)
a.$flags&1&&A.aM(a,29)
a.push(b)},
a_(a,b){var s
a.$flags&1&&A.aM(a,"remove",1)
for(s=0;s<a.length;++s)if(J.aN(a[s],b)){a.splice(s,1)
return!0}return!1},
bW(a,b){A.a5(a).i("p<1>").a(b)
a.$flags&1&&A.aM(a,"addAll",2)
this.bA(a,b)
return},
bA(a,b){var s,r
t.b.a(b)
s=b.length
if(s===0)return
if(a===b)throw A.h(A.an(a))
for(r=0;r<s;++r)a.push(b[r])},
a2(a,b){var s,r
A.a5(a).i("~(1)").a(b)
s=a.length
for(r=0;r<s;++r){b.$1(a[r])
if(a.length!==s)throw A.h(A.an(a))}},
bd(a,b){var s,r=A.fr(a.length,"",!1,t.N)
for(s=0;s<a.length;++s)this.u(r,s,A.o(a[s]))
return r.join(b)},
b6(a,b,c,d){var s,r,q
d.a(b)
A.a5(a).K(d).i("1(1,2)").a(c)
s=a.length
for(r=b,q=0;q<s;++q){r=c.$2(r,a[q])
if(a.length!==s)throw A.h(A.an(a))}return r},
U(a,b){if(!(b>=0&&b<a.length))return A.a(a,b)
return a[b]},
gb5(a){if(a.length>0)return a[0]
throw A.h(A.fm())},
gaf(a){var s=a.length
if(s>0)return a[s-1]
throw A.h(A.fm())},
c8(a,b){var s,r
A.a5(a).i("U(1)").a(b)
s=a.length
for(r=0;r<s;++r){if(!b.$1(a[r]))return!1
if(a.length!==s)throw A.h(A.an(a))}return!0},
bv(a,b){var s,r,q,p,o,n=A.a5(a)
n.i("i(1,1)?").a(b)
a.$flags&2&&A.aM(a,"sort")
s=a.length
if(s<2)return
if(s===2){r=a[0]
q=a[1]
n=b.$2(r,q)
if(typeof n!=="number")return n.cB()
if(n>0){a[0]=q
a[1]=r}return}p=0
if(n.c.b(null))for(o=0;o<a.length;++o)if(a[o]===void 0){a[o]=null;++p}a.sort(A.bg(b,2))
if(p>0)this.bP(a,p)},
bP(a,b){var s,r=a.length
for(;s=r-1,r>0;r=s)if(a[s]===null){a[s]=void 0;--b
if(b===0)break}},
h(a){return A.fn(a,"[","]")},
gN(a){return new J.bk(a,a.length,A.a5(a).i("bk<1>"))},
gv(a){return A.cA(a)},
gq(a){return a.length},
F(a,b){if(!(b>=0&&b<a.length))throw A.h(A.e9(a,b))
return a[b]},
u(a,b,c){A.a5(a).c.a(c)
a.$flags&2&&A.aM(a)
if(!(b>=0&&b<a.length))throw A.h(A.e9(a,b))
a[b]=c},
$ip:1,
$iy:1}
J.cs.prototype={
ct(a){var s,r,q
if(!Array.isArray(a))return null
s=a.$flags|0
if((s&4)!==0)r="const, "
else if((s&2)!==0)r="unmodifiable, "
else r=(s&1)!==0?"fixed, ":""
q="Instance of '"+A.cB(a)+"'"
if(r==="")return q
return q+" ("+r+"length: "+a.length+")"}}
J.d6.prototype={}
J.bk.prototype={
gE(){var s=this.d
return s==null?this.$ti.c.a(s):s},
A(){var s,r=this,q=r.a,p=q.length
if(r.b!==p){q=A.w(q)
throw A.h(q)}s=r.c
if(s>=p){r.d=null
return!1}r.d=q[s]
r.c=s+1
return!0},
$iao:1}
J.bu.prototype={
b1(a,b){var s
A.eP(b)
if(a<b)return-1
else if(a>b)return 1
else if(a===b){if(a===0){s=this.gae(b)
if(this.gae(a)===s)return 0
if(this.gae(a))return-1
return 1}return 0}else if(isNaN(a)){if(isNaN(b))return 0
return 1}else return-1},
gae(a){return a===0?1/a<0:a<0},
ca(a){var s,r
if(a>=0){if(a<=2147483647)return a|0}else if(a>=-2147483648){s=a|0
return a===s?s:s-1}r=Math.floor(a)
if(isFinite(r))return r
throw A.h(A.b2(""+a+".floor()"))},
bm(a){if(a>0){if(a!==1/0)return Math.round(a)}else if(a>-1/0)return 0-Math.round(0-a)
throw A.h(A.b2(""+a+".round()"))},
aC(a,b){var s
if(b>20)throw A.h(A.a4(b,0,20,"fractionDigits",null))
s=a.toFixed(b)
if(a===0&&this.gae(a))return"-"+s
return s},
h(a){if(a===0&&1/a<0)return"-0.0"
else return""+a},
gv(a){var s,r,q,p,o=a|0
if(a===o)return o&536870911
s=Math.abs(a)
r=Math.log(s)/0.6931471805599453|0
q=Math.pow(2,r)
p=s<1?s/q:q/s
return((p*9007199254740992|0)+(p*3542243181176521|0))*599197+r*1259&536870911},
W(a,b){var s=a%b
if(s===0)return 0
if(s>0)return s
return s+b},
L(a,b){return(a|0)===a?a/b|0:this.bV(a,b)},
bV(a,b){var s=a/b
if(s>=-2147483648&&s<=2147483647)return s|0
if(s>0){if(s!==1/0)return Math.floor(s)}else if(s>-1/0)return Math.ceil(s)
throw A.h(A.b2("Result of truncating division is "+A.o(s)+": "+A.o(a)+" ~/ "+b))},
ao(a,b){var s
if(a>0)s=this.aW(a,b)
else{s=b>31?31:b
s=a>>s>>>0}return s},
bT(a,b){if(0>b)throw A.h(A.hj(b))
return this.aW(a,b)},
aW(a,b){return b>31?0:a>>>b},
gO(a){return A.aI(t.H)},
$iL:1,
$iZ:1}
J.bs.prototype={
gO(a){return A.aI(t.S)},
$iS:1,
$ii:1}
J.cu.prototype={
gO(a){return A.aI(t.i)},
$iS:1}
J.aS.prototype={
a0(a,b,c,d){var s=A.cC(b,c,a.length)
return a.substring(0,b)+d+a.substring(s)},
C(a,b,c){var s
if(c<0||c>a.length)throw A.h(A.a4(c,0,a.length,null,null))
s=c+b.length
if(s>a.length)return!1
return b===a.substring(c,s)},
H(a,b){return this.C(a,b,0)},
n(a,b,c){return a.substring(b,A.cC(b,c,a.length))},
ah(a,b){return this.n(a,b,null)},
t(a,b){var s,r
if(0>=b)return""
if(b===1||a.length===0)return a
if(b!==b>>>0)throw A.h(B.I)
for(s=a,r="";;){if((b&1)===1)r=s+r
b=b>>>1
if(b===0)break
s+=s}return r},
ab(a,b,c){var s
if(c<0||c>a.length)throw A.h(A.a4(c,0,a.length,null,null))
s=a.indexOf(b,c)
return s},
bb(a,b){return this.ab(a,b,0)},
h(a){return a},
gv(a){var s,r,q
for(s=a.length,r=0,q=0;q<s;++q){r=r+a.charCodeAt(q)&536870911
r=r+((r&524287)<<10)&536870911
r^=r>>6}r=r+((r&67108863)<<3)&536870911
r^=r>>11
return r+((r&16383)<<15)&536870911},
gO(a){return A.aI(t.N)},
gq(a){return a.length},
$iS:1,
$ifs:1,
$ir:1}
A.bw.prototype={
h(a){return"LateInitializationError: "+this.a}}
A.ck.prototype={
gq(a){return this.a.length},
F(a,b){var s=this.a
if(!(b>=0&&b<s.length))return A.a(s,b)
return s.charCodeAt(b)}}
A.di.prototype={}
A.bp.prototype={}
A.V.prototype={
gN(a){var s=this
return new A.ac(s,s.gq(s),A.N(s).i("ac<V.E>"))}}
A.ac.prototype={
gE(){var s=this.d
return s==null?this.$ti.c.a(s):s},
A(){var s,r=this,q=r.a,p=J.eb(q),o=p.gq(q)
if(r.b!==o)throw A.h(A.an(q))
s=r.c
if(s>=o){r.d=null
return!1}r.d=p.U(q,s);++r.c
return!0},
$iao:1}
A.bA.prototype={
gq(a){return J.ca(this.a)},
U(a,b){return this.b.$1(J.hR(this.a,b))}}
A.bN.prototype={
gN(a){return new A.bO(J.ev(this.a),this.b,this.$ti.i("bO<1>"))}}
A.bO.prototype={
A(){var s,r
for(s=this.a,r=this.b;s.A();)if(r.$1(s.gE()))return!0
return!1},
gE(){return this.a.gE()},
$iao:1}
A.aR.prototype={}
A.aD.prototype={
u(a,b,c){A.N(this).i("aD.E").a(c)
throw A.h(A.b2("Cannot modify an unmodifiable list"))}}
A.b0.prototype={}
A.bF.prototype={
gq(a){return J.ca(this.a)},
U(a,b){var s=this.a,r=J.eb(s)
return r.U(s,r.gq(s)-1-b)}}
A.bW.prototype={$r:"+(1,2)",$s:1}
A.X.prototype={$r:"+(1,2,3)",$s:2}
A.bm.prototype={
h(a){return A.eB(this)},
u(a,b,c){var s=A.N(this)
s.c.a(b)
s.y[1].a(c)
A.i1()},
$iO:1}
A.bn.prototype={
gq(a){return this.b.length},
gbN(){var s=this.$keys
if(s==null){s=Object.keys(this.a)
this.$keys=s}return s},
S(a){if("__proto__"===a)return!1
return this.a.hasOwnProperty(a)},
F(a,b){if(!this.S(b))return null
return this.b[this.a[b]]},
a2(a,b){var s,r,q,p
this.$ti.i("~(1,2)").a(b)
s=this.gbN()
r=this.b
for(q=s.length,p=0;p<q;++p)b.$2(s[p],r[p])}}
A.df.prototype={
$0(){return B.h.ca(1000*this.a.now())},
$S:5}
A.bG.prototype={}
A.dn.prototype={
M(a){var s,r,q=this,p=new RegExp(q.a).exec(a)
if(p==null)return null
s=Object.create(null)
r=q.b
if(r!==-1)s.arguments=p[r+1]
r=q.c
if(r!==-1)s.argumentsExpr=p[r+1]
r=q.d
if(r!==-1)s.expr=p[r+1]
r=q.e
if(r!==-1)s.method=p[r+1]
r=q.f
if(r!==-1)s.receiver=p[r+1]
return s}}
A.bE.prototype={
h(a){return"Null check operator used on a null value"}}
A.cv.prototype={
h(a){var s,r=this,q="NoSuchMethodError: method not found: '",p=r.b
if(p==null)return"NoSuchMethodError: "+r.a
s=r.c
if(s==null)return q+p+"' ("+r.a+")"
return q+p+"' on '"+s+"' ("+r.a+")"}}
A.cH.prototype={
h(a){var s=this.a
return s.length===0?"Error":"Error: "+s}}
A.db.prototype={
h(a){return"Throw of null ('"+(this.a===null?"null":"undefined")+"' from JavaScript)"}}
A.bX.prototype={
h(a){var s,r=this.b
if(r!=null)return r
r=this.a
s=r!==null&&typeof r==="object"?r.stack:null
return this.b=s==null?"":s},
$ib_:1}
A.am.prototype={
h(a){var s=this.constructor,r=s==null?null:s.name
return"Closure '"+A.hy(r==null?"unknown":r)+"'"},
$iay:1,
gcA(){return this},
$C:"$1",
$R:1,
$D:null}
A.ci.prototype={$C:"$0",$R:0}
A.cj.prototype={$C:"$2",$R:2}
A.cF.prototype={}
A.cE.prototype={
h(a){var s=this.$static_name
if(s==null)return"Closure of unknown static method"
return"Closure '"+A.hy(s)+"'"}}
A.aO.prototype={
J(a,b){if(b==null)return!1
if(this===b)return!0
if(!(b instanceof A.aO))return!1
return this.$_target===b.$_target&&this.a===b.a},
gv(a){return(A.ht(this.a)^A.cA(this.$_target))>>>0},
h(a){return"Closure '"+this.$_name+"' of "+("Instance of '"+A.cB(this.a)+"'")}}
A.cD.prototype={
h(a){return"RuntimeError: "+this.a}}
A.ap.prototype={
gq(a){return this.a},
S(a){var s,r
if(typeof a=="string"){s=this.b
if(s==null)return!1
return s[a]!=null}else if(typeof a=="number"&&(a&0x3fffffff)===a){r=this.c
if(r==null)return!1
return r[a]!=null}else return this.cd(a)},
cd(a){var s=this.d
if(s==null)return!1
return this.ad(s[this.ac(a)],a)>=0},
F(a,b){var s,r,q,p,o=null
if(typeof b=="string"){s=this.b
if(s==null)return o
r=s[b]
q=r==null?o:r.b
return q}else if(typeof b=="number"&&(b&0x3fffffff)===b){p=this.c
if(p==null)return o
r=p[b]
q=r==null?o:r.b
return q}else return this.ce(b)},
ce(a){var s,r,q=this.d
if(q==null)return null
s=q[this.ac(a)]
r=this.ad(s,a)
if(r<0)return null
return s[r].b},
u(a,b,c){var s,r,q,p,o,n,m=this,l=A.N(m)
l.c.a(b)
l.y[1].a(c)
if(typeof b=="string"){s=m.b
m.aH(s==null?m.b=m.am():s,b,c)}else if(typeof b=="number"&&(b&0x3fffffff)===b){r=m.c
m.aH(r==null?m.c=m.am():r,b,c)}else{q=m.d
if(q==null)q=m.d=m.am()
p=m.ac(b)
o=q[p]
if(o==null)q[p]=[m.an(b,c)]
else{n=m.ad(o,b)
if(n>=0)o[n].b=c
else o.push(m.an(b,c))}}},
a_(a,b){var s=this
if(typeof b=="string")return s.aU(s.b,b)
else if(typeof b=="number"&&(b&0x3fffffff)===b)return s.aU(s.c,b)
else return s.cf(b)},
cf(a){var s,r,q,p,o=this,n=o.d
if(n==null)return null
s=o.ac(a)
r=n[s]
q=o.ad(r,a)
if(q<0)return null
p=r.splice(q,1)[0]
o.b0(p)
if(r.length===0)delete n[s]
return p.b},
a2(a,b){var s,r,q=this
A.N(q).i("~(1,2)").a(b)
s=q.e
r=q.r
while(s!=null){b.$2(s.a,s.b)
if(r!==q.r)throw A.h(A.an(q))
s=s.c}},
aH(a,b,c){var s,r=A.N(this)
r.c.a(b)
r.y[1].a(c)
s=a[b]
if(s==null)a[b]=this.an(b,c)
else s.b=c},
aU(a,b){var s
if(a==null)return null
s=a[b]
if(s==null)return null
this.b0(s)
delete a[b]
return s.b},
aR(){this.r=this.r+1&1073741823},
an(a,b){var s=this,r=A.N(s),q=new A.d7(r.c.a(a),r.y[1].a(b))
if(s.e==null)s.e=s.f=q
else{r=s.f
r.toString
q.d=r
s.f=r.c=q}++s.a
s.aR()
return q},
b0(a){var s=this,r=a.d,q=a.c
if(r==null)s.e=q
else r.c=q
if(q==null)s.f=r
else q.d=r;--s.a
s.aR()},
ac(a){return J.ak(a)&1073741823},
ad(a,b){var s,r
if(a==null)return-1
s=a.length
for(r=0;r<s;++r)if(J.aN(a[r].a,b))return r
return-1},
h(a){return A.eB(this)},
am(){var s=Object.create(null)
s["<non-identifier-key>"]=s
delete s["<non-identifier-key>"]
return s},
$ifp:1}
A.d7.prototype={}
A.d8.prototype={
gq(a){return this.a.a},
gN(a){var s=this.a
return new A.aA(s,s.r,s.e,this.$ti.i("aA<1>"))}}
A.aA.prototype={
gE(){return this.d},
A(){var s,r=this,q=r.a
if(r.b!==q.r)throw A.h(A.an(q))
s=r.c
if(s==null){r.d=null
return!1}else{r.d=s.a
r.c=s.c
return!0}},
$iao:1}
A.d9.prototype={
gq(a){return this.a.a},
gN(a){var s=this.a
return new A.ab(s,s.r,s.e,this.$ti.i("ab<1>"))}}
A.ab.prototype={
gE(){return this.d},
A(){var s,r=this,q=r.a
if(r.b!==q.r)throw A.h(A.an(q))
s=r.c
if(s==null){r.d=null
return!1}else{r.d=s.b
r.c=s.c
return!0}},
$iao:1}
A.ee.prototype={
$1(a){return this.a(a)},
$S:10}
A.ef.prototype={
$2(a,b){return this.a(a,b)},
$S:11}
A.eg.prototype={
$1(a){return this.a(A.bc(a))},
$S:12}
A.aj.prototype={
h(a){return this.b_(!1)},
b_(a){var s,r,q,p,o,n=this.bK(),m=this.al(),l=(a?"Record ":"")+"("
for(s=n.length,r="",q=0;q<s;++q,r=", "){l+=r
p=n[q]
if(typeof p=="string")l=l+p+": "
if(!(q<m.length))return A.a(m,q)
o=m[q]
l=a?l+A.fu(o):l+A.o(o)}l+=")"
return l.charCodeAt(0)==0?l:l},
bK(){var s,r=this.$s
while($.dT.length<=r)B.b.k($.dT,null)
s=$.dT[r]
if(s==null){s=this.bG()
B.b.u($.dT,r,s)}return s},
bG(){var s,r,q,p=this.$r,o=p.indexOf("("),n=p.substring(1,o),m=p.substring(o),l=m==="()"?0:m.replace(/[^,]/g,"").length+1,k=A.j(new Array(l),t.G)
for(s=0;s<l;++s)k[s]=s
if(n!==""){r=n.split(",")
s=r.length
for(q=l;s>0;){--q;--s
B.b.u(k,q,r[s])}}k=A.i9(k,!1,t.K)
k.$flags=3
return k}}
A.b8.prototype={
al(){return[this.a,this.b]},
J(a,b){if(b==null)return!1
return b instanceof A.b8&&this.$s===b.$s&&J.aN(this.a,b.a)&&J.aN(this.b,b.b)},
gv(a){return A.dc(this.$s,this.a,this.b,B.o)}}
A.b9.prototype={
al(){return[this.a,this.b,this.c]},
J(a,b){var s=this
if(b==null)return!1
return b instanceof A.b9&&s.$s===b.$s&&J.aN(s.a,b.a)&&J.aN(s.b,b.b)&&J.aN(s.c,b.c)},
gv(a){var s=this
return A.dc(s.$s,s.a,s.b,s.c)}}
A.dC.prototype={
p(){var s=this.b
if(s===this)throw A.h(A.m(""))
return s}}
A.bC.prototype={
bM(a,b,c,d){var s=A.a4(b,0,c,d,null)
throw A.h(s)},
aL(a,b,c,d){if(b>>>0!==b||b>c)this.bM(a,b,c,d)}}
A.ae.prototype={
gq(a){return a.length},
$ibv:1}
A.bB.prototype={
u(a,b,c){A.au(c)
a.$flags&2&&A.aM(a)
A.eQ(b,a,a.length)
a[b]=c},
bs(a,b,c,d,e){var s,r,q
t.hb.a(d)
a.$flags&2&&A.aM(a,5)
s=a.length
this.aL(a,b,s,"start")
this.aL(a,c,s,"end")
if(b>c)A.l(A.a4(b,0,c,null,null))
r=c-b
if(e<0)A.l(A.al(e,null))
if(16-e<r)A.l(A.fx("Not enough elements"))
q=e!==0||16!==r?d.subarray(e,e+r):d
a.set(q,b)
return},
$ip:1,
$iy:1}
A.cx.prototype={
gO(a){return B.a_},
F(a,b){A.eQ(b,a,a.length)
return a[b]},
$iS:1}
A.bD.prototype={
gO(a){return B.a1},
gq(a){return a.length},
F(a,b){A.eQ(b,a,a.length)
return a[b]},
$iS:1,
$ieJ:1}
A.bS.prototype={}
A.bT.prototype={}
A.a0.prototype={
i(a){return A.c0(v.typeUniverse,this,a)},
K(a){return A.fS(v.typeUniverse,this,a)}}
A.cS.prototype={}
A.dY.prototype={
h(a){return A.K(this.a,null)}}
A.cQ.prototype={
h(a){return this.a}}
A.ba.prototype={$iaf:1}
A.dz.prototype={
$1(a){var s=this.a,r=s.a
s.a=null
r.$0()},
$S:6}
A.dy.prototype={
$1(a){var s,r
this.a.a=t.M.a(a)
s=this.b
r=this.c
s.firstChild?s.removeChild(r):s.appendChild(r)},
$S:13}
A.dA.prototype={
$0(){this.a.$0()},
$S:7}
A.dB.prototype={
$0(){this.a.$0()},
$S:7}
A.dW.prototype={
bz(a,b){if(self.setTimeout!=null)self.setTimeout(A.bg(new A.dX(this,b),0),a)
else throw A.h(A.b2("`setTimeout()` not found."))}}
A.dX.prototype={
$0(){this.b.$0()},
$S:0}
A.a8.prototype={
h(a){return A.o(this.a)},
$iu:1,
ga5(){return this.b}}
A.bR.prototype={
cg(a){if((this.c&15)!==6)return!0
return this.b.b.aB(t.al.a(this.d),a.a,t.y,t.K)},
cb(a){var s,r=this,q=r.e,p=null,o=t.A,n=t.K,m=a.a,l=r.b.b
if(t.Q.b(q))p=l.co(q,m,a.b,o,n,t.l)
else p=l.aB(t.v.a(q),m,o,n)
try{o=r.$ti.i("2/").a(p)
return o}catch(s){if(t.eK.b(A.c9(s))){if((r.c&1)!==0)throw A.h(A.al("The error handler of Future.then must return a value of the returned future's type","onError"))
throw A.h(A.al("The error handler of Future.catchError must return a value of the future's type","onError"))}else throw s}}}
A.W.prototype={
cs(a,b,c){var s,r,q=this.$ti
q.K(c).i("1/(2)").a(a)
s=$.A
if(s===B.j){if(!t.Q.b(b)&&!t.v.b(b))throw A.h(A.fc(b,"onError",u.c))}else{c.i("@<0/>").K(q.c).i("1(2)").a(a)
b=A.jI(b,s)}r=new A.W(s,c.i("W<0>"))
this.aI(new A.bR(r,3,a,b,q.i("@<1>").K(c).i("bR<1,2>")))
return r},
bR(a){this.a=this.a&1|16
this.c=a},
a6(a){this.a=a.a&30|this.a&1
this.c=a.c},
aI(a){var s,r=this,q=r.a
if(q<=3){a.a=t.F.a(r.c)
r.c=a}else{if((q&4)!==0){s=t._.a(r.c)
if((s.a&24)===0){s.aI(a)
return}r.a6(s)}A.eU(null,null,r.b,t.M.a(new A.dK(r,a)))}},
aS(a){var s,r,q,p,o,n,m=this,l={}
l.a=a
if(a==null)return
s=m.a
if(s<=3){r=t.F.a(m.c)
m.c=a
if(r!=null){q=a.a
for(p=a;q!=null;p=q,q=o)o=q.a
p.a=r}}else{if((s&4)!==0){n=t._.a(m.c)
if((n.a&24)===0){n.aS(a)
return}m.a6(n)}l.a=m.a8(a)
A.eU(null,null,m.b,t.M.a(new A.dM(l,m)))}},
a7(){var s=t.F.a(this.c)
this.c=null
return this.a8(s)},
a8(a){var s,r,q
for(s=a,r=null;s!=null;r=s,s=q){q=s.a
s.a=r}return r},
bF(a){var s,r,q=this
if((a.a&16)!==0){s=q.b===a.b
s=!(s||s)}else s=!1
if(s)return
r=q.a7()
q.a6(a)
A.b7(q,r)},
aM(a){var s=this.a7()
this.bR(a)
A.b7(this,s)},
bC(a){this.a^=2
A.eU(null,null,this.b,t.M.a(new A.dL(this,a)))},
$icq:1}
A.dK.prototype={
$0(){A.b7(this.a,this.b)},
$S:0}
A.dM.prototype={
$0(){A.b7(this.b,this.a.a)},
$S:0}
A.dL.prototype={
$0(){this.a.aM(this.b)},
$S:0}
A.dP.prototype={
$0(){var s,r,q,p,o,n,m,l,k=this,j=null
try{q=k.a.a
j=q.b.b.cn(t.fO.a(q.d),t.A)}catch(p){s=A.c9(p)
r=A.bh(p)
if(k.c&&t.n.a(k.b.a.c).a===s){q=k.a
q.c=t.n.a(k.b.a.c)}else{q=s
o=r
if(o==null)o=A.ew(q)
n=k.a
n.c=new A.a8(q,o)
q=n}q.b=!0
return}if(j instanceof A.W&&(j.a&24)!==0){if((j.a&16)!==0){q=k.a
q.c=t.n.a(j.c)
q.b=!0}return}if(j instanceof A.W){m=k.b.a
l=new A.W(m.b,m.$ti)
j.cs(new A.dQ(l,m),new A.dR(l),t.o)
q=k.a
q.c=l
q.b=!1}},
$S:0}
A.dQ.prototype={
$1(a){this.a.bF(this.b)},
$S:6}
A.dR.prototype={
$2(a,b){A.c5(a)
t.l.a(b)
this.a.aM(new A.a8(a,b))},
$S:14}
A.dO.prototype={
$0(){var s,r,q,p,o,n,m,l
try{q=this.a
p=q.a
o=p.$ti
n=o.c
m=n.a(this.b)
q.c=p.b.b.aB(o.i("2/(1)").a(p.d),m,o.i("2/"),n)}catch(l){s=A.c9(l)
r=A.bh(l)
q=s
p=r
if(p==null)p=A.ew(q)
o=this.a
o.c=new A.a8(q,p)
o.b=!0}},
$S:0}
A.dN.prototype={
$0(){var s,r,q,p,o,n,m,l=this
try{s=t.n.a(l.a.a.c)
p=l.b
if(p.a.cg(s)&&p.a.e!=null){p.c=p.a.cb(s)
p.b=!1}}catch(o){r=A.c9(o)
q=A.bh(o)
p=t.n.a(l.a.a.c)
if(p.a===r){n=l.b
n.c=p
p=n}else{p=r
n=q
if(n==null)n=A.ew(p)
m=l.b
m.c=new A.a8(p,n)
p=m}p.b=!0}},
$S:0}
A.cM.prototype={}
A.bK.prototype={
gq(a){var s,r,q=this,p={},o=new A.W($.A,t.fJ)
p.a=0
s=A.N(q)
r=s.i("~(1)?").a(new A.dl(p,q))
t.g5.a(new A.dm(p,o))
A.ai(q.a,q.b,r,!1,s.c)
return o}}
A.dl.prototype={
$1(a){A.N(this.b).c.a(a);++this.a.a},
$S(){return A.N(this.b).i("~(1)")}}
A.dm.prototype={
$0(){var s=this.b,r=s.$ti,q=r.i("1/").a(this.a.a),p=s.a7()
r.c.a(q)
s.a=8
s.c=q
A.b7(s,p)},
$S:0}
A.c4.prototype={$ifH:1}
A.cT.prototype={
cp(a){var s,r,q
t.M.a(a)
try{if(B.j===$.A){a.$0()
return}A.hc(null,null,this,a,t.o)}catch(q){s=A.c9(q)
r=A.bh(q)
A.e4(A.c5(s),t.l.a(r))}},
cq(a,b,c){var s,r,q
c.i("~(0)").a(a)
c.a(b)
try{if(B.j===$.A){a.$1(b)
return}A.hd(null,null,this,a,b,t.o,c)}catch(q){s=A.c9(q)
r=A.bh(q)
A.e4(A.c5(s),t.l.a(r))}},
bX(a){return new A.dU(this,t.M.a(a))},
bY(a,b){return new A.dV(this,b.i("~(0)").a(a),b)},
cn(a,b){b.i("0()").a(a)
if($.A===B.j)return a.$0()
return A.hc(null,null,this,a,b)},
aB(a,b,c,d){c.i("@<0>").K(d).i("1(2)").a(a)
d.a(b)
if($.A===B.j)return a.$1(b)
return A.hd(null,null,this,a,b,c,d)},
co(a,b,c,d,e,f){d.i("@<0>").K(e).K(f).i("1(2,3)").a(a)
e.a(b)
f.a(c)
if($.A===B.j)return a.$2(b,c)
return A.jJ(null,null,this,a,b,c,d,e,f)}}
A.dU.prototype={
$0(){return this.a.cp(this.b)},
$S:0}
A.dV.prototype={
$1(a){var s=this.c
return this.a.cq(this.b,s.a(a),s)},
$S(){return this.c.i("~(0)")}}
A.e5.prototype={
$0(){A.i3(this.a,this.b)},
$S:0}
A.G.prototype={
gN(a){return new A.ac(a,this.gq(a),A.bi(a).i("ac<G.E>"))},
U(a,b){return this.F(a,b)},
c9(a,b,c,d){var s
A.bi(a).i("G.E?").a(d)
A.cC(b,c,this.gq(a))
for(s=b;s<c;++s)this.u(a,s,d)},
h(a){return A.fn(a,"[","]")},
$ip:1,
$iy:1}
A.by.prototype={
S(a){return this.S(a)},
gq(a){return this.a},
h(a){return A.eB(this)},
$iO:1}
A.da.prototype={
$2(a,b){var s,r=this.a
if(!r.a)this.b.a+=", "
r.a=!1
r=this.b
s=A.o(a)
r.a=(r.a+=s)+": "
s=A.o(b)
r.a+=s},
$S:15}
A.cW.prototype={
u(a,b,c){var s=this.$ti
s.c.a(b)
s.y[1].a(c)
throw A.h(A.b2("Cannot modify unmodifiable map"))}}
A.bz.prototype={
F(a,b){return this.a.F(0,b)},
u(a,b,c){var s=this.$ti
this.a.u(0,s.c.a(b),s.y[1].a(c))},
S(a){return this.a.S(a)},
gq(a){var s=this.a
return s.gq(s)},
h(a){return this.a.h(0)},
$iO:1}
A.b1.prototype={}
A.c1.prototype={}
A.e1.prototype={
$0(){var s,r
try{s=new TextDecoder("utf-8",{fatal:true})
return s}catch(r){}return null},
$S:8}
A.e0.prototype={
$0(){var s,r
try{s=new TextDecoder("utf-8",{fatal:false})
return s}catch(r){}return null},
$S:8}
A.cg.prototype={
cj(a3,a4,a5){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/",a1="Invalid base64 encoding length ",a2=a3.length
a5=A.cC(a4,a5,a2)
s=$.hK()
for(r=s.length,q=a4,p=q,o=null,n=-1,m=-1,l=0;q<a5;q=k){k=q+1
if(!(q<a2))return A.a(a3,q)
j=a3.charCodeAt(q)
if(j===37){i=k+2
if(i<=a5){if(!(k<a2))return A.a(a3,k)
h=A.ed(a3.charCodeAt(k))
g=k+1
if(!(g<a2))return A.a(a3,g)
f=A.ed(a3.charCodeAt(g))
e=h*16+f-(f&256)
if(e===37)e=-1
k=i}else e=-1}else e=j
if(0<=e&&e<=127){if(!(e>=0&&e<r))return A.a(s,e)
d=s[e]
if(d>=0){if(!(d<64))return A.a(a0,d)
e=a0.charCodeAt(d)
if(e===j)continue
j=e}else{if(d===-1){if(n<0){g=o==null?null:o.a.length
if(g==null)g=0
n=g+(q-p)
m=q}++l
if(j===61)continue}j=e}if(d!==-2){if(o==null){o=new A.H("")
g=o}else g=o
g.a+=B.a.n(a3,p,q)
c=A.aB(j)
g.a+=c
p=k
continue}}throw A.h(A.E("Invalid base64 data",a3,q))}if(o!=null){a2=B.a.n(a3,p,a5)
a2=o.a+=a2
r=a2.length
if(n>=0)A.fd(a3,m,a5,n,l,r)
else{b=B.d.W(r-1,4)+1
if(b===1)throw A.h(A.E(a1,a3,a5))
while(b<4){a2+="="
o.a=a2;++b}}a2=o.a
return B.a.a0(a3,a4,a5,a2.charCodeAt(0)==0?a2:a2)}a=a5-a4
if(n>=0)A.fd(a3,m,a5,n,l,a)
else{b=B.d.W(a,4)
if(b===1)throw A.h(A.E(a1,a3,a5))
if(b>1)a3=B.a.a0(a3,a5,a5,b===2?"==":"=")}return a3}}
A.d1.prototype={}
A.aP.prototype={}
A.cm.prototype={}
A.co.prototype={}
A.cK.prototype={}
A.dt.prototype={
c_(a){return new A.e_(this.a).bI(t.L.a(a),0,null,!0)}}
A.e_.prototype={
bI(a,b,c,d){var s,r,q,p,o,n,m,l=this
t.L.a(a)
s=A.cC(b,c,J.ca(a))
if(b===s)return""
if(a instanceof Uint8Array){r=a
q=r
p=0}else{q=A.j8(a,b,s)
s-=b
p=b
b=0}if(s-b>=15){o=l.a
n=A.j7(o,q,b,s)
if(n!=null){if(!o)return n
if(n.indexOf("\ufffd")<0)return n}}n=l.ai(q,b,s,!0)
o=l.b
if((o&1)!==0){m=A.j9(o)
l.b=0
throw A.h(A.E(m,a,p+l.c))}return n},
ai(a,b,c,d){var s,r,q=this
if(c-b>1000){s=B.d.L(b+c,2)
r=q.ai(a,b,s,!1)
if((q.b&1)!==0)return r
return r+q.ai(a,s,c,d)}return q.c6(a,b,c,d)},
c6(a,b,a0,a1){var s,r,q,p,o,n,m,l,k=this,j="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFFFFFFFFFFFFFFFFGGGGGGGGGGGGGGGGHHHHHHHHHHHHHHHHHHHHHHHHHHHIHHHJEEBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBKCCCCCCCCCCCCDCLONNNMEEEEEEEEEEE",i=" \x000:XECCCCCN:lDb \x000:XECCCCCNvlDb \x000:XECCCCCN:lDb AAAAA\x00\x00\x00\x00\x00AAAAA00000AAAAA:::::AAAAAGG000AAAAA00KKKAAAAAG::::AAAAA:IIIIAAAAA000\x800AAAAA\x00\x00\x00\x00 AAAAA",h=65533,g=k.b,f=k.c,e=new A.H(""),d=b+1,c=a.length
if(!(b>=0&&b<c))return A.a(a,b)
s=a[b]
A:for(r=k.a;;){for(;;d=o){if(!(s>=0&&s<256))return A.a(j,s)
q=j.charCodeAt(s)&31
f=g<=32?s&61694>>>q:(s&63|f<<6)>>>0
p=g+q
if(!(p>=0&&p<144))return A.a(i,p)
g=i.charCodeAt(p)
if(g===0){p=A.aB(f)
e.a+=p
if(d===a0)break A
break}else if((g&1)!==0){if(r)switch(g){case 69:case 67:p=A.aB(h)
e.a+=p
break
case 65:p=A.aB(h)
e.a+=p;--d
break
default:p=A.aB(h)
e.a=(e.a+=p)+p
break}else{k.b=g
k.c=d-1
return""}g=0}if(d===a0)break A
o=d+1
if(!(d>=0&&d<c))return A.a(a,d)
s=a[d]}o=d+1
if(!(d>=0&&d<c))return A.a(a,d)
s=a[d]
if(s<128){for(;;){if(!(o<a0)){n=a0
break}m=o+1
if(!(o>=0&&o<c))return A.a(a,o)
s=a[o]
if(s>=128){n=m-1
o=m
break}o=m}if(n-d<20)for(l=d;l<n;++l){if(!(l<c))return A.a(a,l)
p=A.aB(a[l])
e.a+=p}else{p=A.fz(a,d,n)
e.a+=p}if(n===a0)break A
d=o}else d=o}if(a1&&g>32)if(r){c=A.aB(h)
e.a+=c}else{k.b=77
k.c=a0
return""}k.b=g
k.c=f
c=e.a
return c.charCodeAt(0)==0?c:c}}
A.dH.prototype={
h(a){return this.aN()}}
A.u.prototype={
ga5(){return A.ie(this)}}
A.ce.prototype={
h(a){var s=this.a
if(s!=null)return"Assertion failed: "+A.d5(s)
return"Assertion failed"}}
A.af.prototype={}
A.a2.prototype={
gak(){return"Invalid argument"+(!this.a?"(s)":"")},
gaj(){return""},
h(a){var s=this,r=s.c,q=r==null?"":" ("+r+")",p=s.d,o=p==null?"":": "+A.o(p),n=s.gak()+q+o
if(!s.a)return n
return n+s.gaj()+": "+A.d5(s.gav())},
gav(){return this.b}}
A.aY.prototype={
gav(){return A.h1(this.b)},
gak(){return"RangeError"},
gaj(){var s,r=this.e,q=this.f
if(r==null)s=q!=null?": Not less than or equal to "+A.o(q):""
else if(q==null)s=": Not greater than or equal to "+A.o(r)
else if(q>r)s=": Not in inclusive range "+A.o(r)+".."+A.o(q)
else s=q<r?": Valid value range is empty":": Only valid value is "+A.o(r)
return s}}
A.cr.prototype={
gav(){return A.au(this.b)},
gak(){return"RangeError"},
gaj(){if(A.au(this.b)<0)return": index must not be negative"
var s=this.f
if(s===0)return": no indices are valid"
return": index should be less than "+s},
gq(a){return this.f}}
A.bM.prototype={
h(a){return"Unsupported operation: "+this.a}}
A.cG.prototype={
h(a){return"UnimplementedError: "+this.a}}
A.bJ.prototype={
h(a){return"Bad state: "+this.a}}
A.cl.prototype={
h(a){var s=this.a
if(s==null)return"Concurrent modification during iteration."
return"Concurrent modification during iteration: "+A.d5(s)+"."}}
A.cy.prototype={
h(a){return"Out of Memory"},
ga5(){return null},
$iu:1}
A.bI.prototype={
h(a){return"Stack Overflow"},
ga5(){return null},
$iu:1}
A.dJ.prototype={
h(a){return"Exception: "+this.a}}
A.a9.prototype={
h(a){var s,r,q,p,o,n,m,l,k,j,i,h=this.a,g=""!==h?"FormatException: "+h:"FormatException",f=this.c,e=this.b
if(typeof e=="string"){if(f!=null)s=f<0||f>e.length
else s=!1
if(s)f=null
if(f==null){if(e.length>78)e=B.a.n(e,0,75)+"..."
return g+"\n"+e}for(r=e.length,q=1,p=0,o=!1,n=0;n<f;++n){if(!(n<r))return A.a(e,n)
m=e.charCodeAt(n)
if(m===10){if(p!==n||!o)++q
p=n+1
o=!1}else if(m===13){++q
p=n+1
o=!0}}g=q>1?g+(" (at line "+q+", character "+(f-p+1)+")\n"):g+(" (at character "+(f+1)+")\n")
for(n=f;n<r;++n){if(!(n>=0))return A.a(e,n)
m=e.charCodeAt(n)
if(m===10||m===13){r=n
break}}l=""
if(r-p>78){k="..."
if(f-p<75){j=p+75
i=p}else{if(r-f<75){i=r-75
j=r
k=""}else{i=f-36
j=f+36}l="..."}}else{j=r
i=p
k=""}return g+l+B.a.n(e,i,j)+k+"\n"+B.a.t(" ",f-i+l.length)+"^\n"}else return f!=null?g+(" (at offset "+A.o(f)+")"):g}}
A.p.prototype={
gq(a){var s,r=this.gN(this)
for(s=0;r.A();)++s
return s},
U(a,b){var s,r
A.fv(b,"index")
s=this.gN(this)
for(r=b;s.A();){if(r===0)return s.gE();--r}throw A.h(A.fl(b,b-r,this,"index"))},
h(a){return A.i5(this,"(",")")}}
A.Q.prototype={
gv(a){return A.q.prototype.gv.call(this,0)},
h(a){return"null"}}
A.q.prototype={$iq:1,
J(a,b){return this===b},
gv(a){return A.cA(this)},
h(a){return"Instance of '"+A.cB(this)+"'"},
gO(a){return A.eZ(this)},
toString(){return this.h(this)}}
A.cV.prototype={
h(a){return""},
$ib_:1}
A.dk.prototype={
gc7(){var s,r=this.b
if(r==null)r=$.eE.$0()
s=r-this.a
if($.f8()===1e6)return s
return s*1000}}
A.H.prototype={
gq(a){return this.a.length},
h(a){var s=this.a
return s.charCodeAt(0)==0?s:s},
$iim:1}
A.ds.prototype={
$2(a,b){var s,r,q,p
t.I.a(a)
A.bc(b)
s=B.a.bb(b,"=")
if(s===-1){if(b!=="")a.u(0,A.eO(b,0,b.length,this.a,!0),"")}else if(s!==0){r=B.a.n(b,0,s)
q=B.a.ah(b,s+1)
p=this.a
a.u(0,A.eO(r,0,r.length,p,!0),A.eO(q,0,q.length,p,!0))}return a},
$S:16}
A.dr.prototype={
$2(a,b){throw A.h(A.E("Illegal IPv6 address, "+a,this.a,b))},
$S:17}
A.c2.prototype={
gaZ(){var s,r,q,p,o=this,n=o.w
if(n===$){s=o.a
r=s.length!==0?s+":":""
q=o.c
p=q==null
if(!p||s==="file"){s=r+"//"
r=o.b
if(r.length!==0)s=s+r+"@"
if(!p)s+=q
r=o.d
if(r!=null)s=s+":"+A.o(r)}else s=r
s+=o.e
r=o.f
if(r!=null)s=s+"?"+r
r=o.r
if(r!=null)s=s+"#"+r
n=o.w=s.charCodeAt(0)==0?s:s}return n},
gv(a){var s,r=this,q=r.y
if(q===$){s=B.a.gv(r.gaZ())
r.y!==$&&A.hx()
r.y=s
q=s}return q},
gbk(){var s,r=this,q=r.z
if(q===$){s=r.f
s=A.fE(s==null?"":s)
r.z!==$&&A.hx()
q=r.z=new A.b1(s,t.d)}return q},
gbq(){return this.b},
gar(a){var s=this.c
if(s==null)return""
if(B.a.H(s,"[")&&!B.a.C(s,"v",1))return B.a.n(s,1,s.length-1)
return s},
gaz(a){var s=this.d
return s==null?A.fT(this.a):s},
gaA(){var s=this.f
return s==null?"":s},
gb7(){var s=this.r
return s==null?"":s},
gb8(){return this.c!=null},
gba(){return this.f!=null},
gb9(){return this.r!=null},
h(a){return this.gaZ()},
J(a,b){var s,r,q,p=this
if(b==null)return!1
if(p===b)return!0
s=!1
if(t.p.b(b))if(p.a===b.gaD())if(p.c!=null===b.gb8())if(p.b===b.gbq())if(p.gar(0)===b.gar(b))if(p.gaz(0)===b.gaz(b))if(p.e===b.gbi(b)){r=p.f
q=r==null
if(!q===b.gba()){if(q)r=""
if(r===b.gaA()){r=p.r
q=r==null
if(!q===b.gb9()){s=q?"":r
s=s===b.gb7()}}}}return s},
$icI:1,
gaD(){return this.a},
gbi(a){return this.e}}
A.dq.prototype={
gbp(){var s,r,q,p,o=this,n=null,m=o.c
if(m==null){m=o.b
if(0>=m.length)return A.a(m,0)
s=o.a
m=m[0]+1
r=B.a.ab(s,"?",m)
q=s.length
if(r>=0){p=A.c3(s,r+1,q,256,!1,!1)
q=r}else p=n
m=o.c=new A.cP("data","",n,n,A.c3(s,m,q,128,!1,!1),p,n)}return m},
h(a){var s,r=this.b
if(0>=r.length)return A.a(r,0)
s=this.a
return r[0]===-1?"data:"+s:s}}
A.cU.prototype={
gb8(){return this.c>0},
gba(){return this.f<this.r},
gb9(){return this.r<this.a.length},
gaD(){var s=this.w
return s==null?this.w=this.bH():s},
bH(){var s,r=this,q=r.b
if(q<=0)return""
s=q===4
if(s&&B.a.H(r.a,"http"))return"http"
if(q===5&&B.a.H(r.a,"https"))return"https"
if(s&&B.a.H(r.a,"file"))return"file"
if(q===7&&B.a.H(r.a,"package"))return"package"
return B.a.n(r.a,0,q)},
gbq(){var s=this.c,r=this.b+3
return s>r?B.a.n(this.a,r,s-1):""},
gar(a){var s=this.c
return s>0?B.a.n(this.a,s,this.d):""},
gaz(a){var s,r=this
if(r.c>0&&r.d+1<r.e)return A.kd(B.a.n(r.a,r.d+1,r.e))
s=r.b
if(s===4&&B.a.H(r.a,"http"))return 80
if(s===5&&B.a.H(r.a,"https"))return 443
return 0},
gbi(a){return B.a.n(this.a,this.e,this.f)},
gaA(){var s=this.f,r=this.r
return s<r?B.a.n(this.a,s+1,r):""},
gb7(){var s=this.r,r=this.a
return s<r.length?B.a.ah(r,s+1):""},
gbk(){if(this.f>=this.r)return B.R
return new A.b1(A.fE(this.gaA()),t.d)},
gv(a){var s=this.x
return s==null?this.x=B.a.gv(this.a):s},
J(a,b){if(b==null)return!1
if(this===b)return!0
return t.p.b(b)&&this.a===b.h(0)},
h(a){return this.a},
$icI:1}
A.cP.prototype={}
A.f.prototype={}
A.cc.prototype={
h(a){var s=String(a)
s.toString
return s}}
A.cd.prototype={
h(a){var s=String(a)
s.toString
return s}}
A.aw.prototype={
sa3(a,b){a.height=b},
scz(a,b){a.width=b},
$iaw:1}
A.bl.prototype={
saa(a,b){a.fillStyle=b},
sag(a,b){a.strokeStyle=b}}
A.a3.prototype={
gq(a){return a.length}}
A.aQ.prototype={
gq(a){var s=a.length
s.toString
return s}}
A.d2.prototype={}
A.cn.prototype={
h(a){var s=String(a)
s.toString
return s}}
A.bo.prototype={
h(a){var s,r,q,p=a.left
p.toString
s=a.top
s.toString
r=a.width
r.toString
q=a.height
q.toString
return"Rectangle ("+A.o(p)+", "+A.o(s)+") "+A.o(r)+" x "+A.o(q)},
J(a,b){var s,r,q
if(b==null)return!1
s=!1
if(t.x.b(b)){r=a.left
r.toString
q=b.left
q.toString
if(r===q){r=a.top
r.toString
q=b.top
q.toString
if(r===q){r=a.width
r.toString
q=b.width
q.toString
if(r===q){s=a.height
s.toString
r=b.height
r.toString
r=s===r
s=r}}}}return s},
gv(a){var s,r,q,p=a.left
p.toString
s=a.top
s.toString
r=a.width
r.toString
q=a.height
q.toString
return A.dc(p,s,r,q)},
$ieF:1}
A.B.prototype={
h(a){var s=a.localName
s.toString
return s},
gbf(a){return new A.ah(a,"change",!1,t.E)},
gbg(a){return new A.ah(a,"click",!1,t.C)},
$iB:1}
A.c.prototype={
gbn(a){return A.h4(a.target)},
$ic:1}
A.v.prototype={
bB(a,b,c,d){return a.addEventListener(b,A.bg(t.B.a(c),1),!1)},
$iv:1}
A.cp.prototype={
gq(a){return a.length}}
A.bq.prototype={
sbZ(a,b){a.checked=b},
$ifi:1}
A.aV.prototype={
h(a){var s=String(a)
s.toString
return s},
$iaV:1}
A.P.prototype={$iP:1}
A.M.prototype={
h(a){var s=a.nodeValue
return s==null?this.bx(a):s},
scr(a,b){a.textContent=b}}
A.aC.prototype={
gq(a){return a.length},
scv(a,b){a.value=b},
$iaC:1}
A.a1.prototype={}
A.b3.prototype={
bl(a,b){var s
t.r.a(b)
this.bJ(a)
s=A.hh(b,t.H)
s.toString
return this.bQ(a,s)},
bQ(a,b){var s=a.requestAnimationFrame(A.bg(t.r.a(b),1))
s.toString
return s},
bJ(a){var s=!!(a.requestAnimationFrame&&a.cancelAnimationFrame)
s.toString
if(s)return;(function(b){var r=["ms","moz","webkit","o"]
for(var q=0;q<r.length&&!b.requestAnimationFrame;++q){b.requestAnimationFrame=b[r[q]+"RequestAnimationFrame"]
b.cancelAnimationFrame=b[r[q]+"CancelAnimationFrame"]||b[r[q]+"CancelRequestAnimationFrame"]}if(b.requestAnimationFrame&&b.cancelAnimationFrame)return
b.requestAnimationFrame=function(c){return window.setTimeout(function(){c(Date.now())},16)}
b.cancelAnimationFrame=function(c){clearTimeout(c)}})(a)},
$idu:1}
A.bP.prototype={
h(a){var s,r,q,p=a.left
p.toString
s=a.top
s.toString
r=a.width
r.toString
q=a.height
q.toString
return"Rectangle ("+A.o(p)+", "+A.o(s)+") "+A.o(r)+" x "+A.o(q)},
J(a,b){var s,r,q
if(b==null)return!1
s=!1
if(t.x.b(b)){r=a.left
r.toString
q=b.left
q.toString
if(r===q){r=a.top
r.toString
q=b.top
q.toString
if(r===q){r=a.width
r.toString
q=b.width
q.toString
if(r===q){s=a.height
s.toString
r=b.height
r.toString
r=s===r
s=r}}}}return s},
gv(a){var s,r,q,p=a.left
p.toString
s=a.top
s.toString
r=a.width
r.toString
q=a.height
q.toString
return A.dc(p,s,r,q)}}
A.ex.prototype={}
A.bQ.prototype={}
A.ah.prototype={}
A.cR.prototype={}
A.dI.prototype={
$1(a){return this.a.$1(t.z.a(a))},
$S:2}
A.cO.prototype={$in:1,$iv:1,$idu:1}
A.cN.prototype={}
A.cL.prototype={
gbn(a){var s=a.target
s.toString
return s}}
A.bV.prototype={
aG(a){var s,r,q,p,o,n,m,l=this,k=4294967296
do{s=a>>>0
a=B.d.L(a-s,k)
r=a>>>0
a=B.d.L(a-r,k)
q=(~s>>>0)+(s<<21>>>0)
p=q>>>0
r=(~r>>>0)+((r<<21|s>>>11)>>>0)+B.d.L(q-p,k)>>>0
q=((p^(p>>>24|r<<8))>>>0)*265
s=q>>>0
r=((r^r>>>24)>>>0)*265+B.d.L(q-s,k)>>>0
q=((s^(s>>>14|r<<18))>>>0)*21
s=q>>>0
r=((r^r>>>14)>>>0)*21+B.d.L(q-s,k)>>>0
s=(s^(s>>>28|r<<4))>>>0
r=(r^r>>>28)>>>0
q=(s<<31>>>0)+s
p=q>>>0
o=B.d.L(q-p,k)
q=l.a*1037
n=l.a=q>>>0
m=l.b*1037+B.d.L(q-n,k)>>>0
l.b=m
n=(n^p)>>>0
l.a=n
o=(m^r+((r<<31|s>>>1)>>>0)+o>>>0)>>>0
l.b=o}while(a!==0)
if(o===0&&n===0)l.a=23063
l.P()
l.P()
l.P()
l.P()},
P(){var s=this,r=s.a,q=4294901760*r,p=q>>>0,o=55905*r,n=o>>>0,m=n+p+s.b
r=m>>>0
s.a=r
s.b=B.d.L(o-n+(q-p)+(m-r),4294967296)>>>0},
a4(a){var s,r,q,p=this
if(a<=0||a>4294967296)throw A.h(A.ij("max must be in range 0 < max \u2264 2^32, was "+a))
s=a-1
if((a&s)===0){p.P()
return(p.a&s)>>>0}do{p.P()
r=p.a
q=r%a}while(r-q+a>=4294967296)
return q},
B(){var s,r=this
r.P()
s=r.a
r.P()
return((s&67108863)*134217728+(r.a&134217727))/9007199254740992},
$idh:1}
A.e.prototype={
gbf(a){return new A.ah(a,"change",!1,t.E)},
gbg(a){return new A.ah(a,"click",!1,t.C)}}
A.bU.prototype={
sa3(a,b){this.e=A.au(b)}}
A.d3.prototype={
aJ(){var s,r=this.b,q=r.length
if(q!==0){if(0>=q)return A.a(r,-1)
s=r.pop()
B.b.u(this.a,s,new A.bU(B.q))
return s}r=this.a
B.b.k(r,new A.bU(B.q))
return r.length-1},
aO(a){var s=this.a
if(!(a>=0&&a<s.length))return A.a(s,a)
s[a].e=-1
B.b.k(this.b,a)},
ci(a,b,c){var s,r,q,p,o,n,m,l=this.a
if(!(a>=0&&a<l.length))return A.a(l,a)
s=l[a]
l=s.a
if(l.b3(0,b))if(b.au(0.4).b3(0,l))return!1
this.bO(a)
r=b.au(0.1)
q=c.t(0,4)
l=q.a
p=r.a
if(l<0)p+=l
o=q.b
n=r.b
if(o<0)n+=o
m=r.c
l=l>0?m+l:m
m=r.d
s.a=new A.a7(p,n,l,o>0?m+o:m)
this.aQ(a)
return s.r=!0},
aQ(a){var s,r,q,p,o,n,m,l,k,j,i,h,g,f=this,e=f.c
if(e===-1){f.c=a
s=f.a
if(!(a>=0&&a<s.length))return A.a(s,a)
s[a].b=-1
return}s=f.a
if(!(a>=0&&a<s.length))return A.a(s,a)
r=s[a].a
for(;;){if(!(e>=0&&e<s.length))return A.a(s,e)
q=s[e]
p=q.c
if(!(p!==-1))break
o=q.a
n=o.a1(r)
m=2*(n.c-n.a+(n.d-n.b))
l=2*m
o=new A.d4(f,r,2*(m-2*(o.c-o.a+(o.d-o.b))))
k=o.$1(p)
j=o.$1(q.d)
if(l<k&&l<j)break
e=k<j?q.c:q.d}if(!(e<s.length))return A.a(s,e)
i=s[e].b
h=f.aJ()
q=s.length
if(!(h>=0&&h<q))return A.a(s,h)
p=s[h]
p.b=i
if(!(e<q))return A.a(s,e)
o=s[e]
p.a=r.a1(o.a)
if(!(e<q))return A.a(s,e)
p.e=o.e+1
p.c=e
p.d=a
if(!(e<q))return A.a(s,e)
o.b=h
if(!(a<q))return A.a(s,a)
s[a].b=h
if(i!==-1){if(!(i>=0&&i<q))return A.a(s,i)
g=s[i]
if(g.c===e)g.c=h
else g.d=h}else f.c=h
if(!(a<q))return A.a(s,a)
f.aT(h)},
bO(a){var s,r,q,p,o,n,m,l=this
if(a===l.c){l.c=-1
return}s=l.a
r=s.length
if(!(a>=0&&a<r))return A.a(s,a)
q=s[a].b
if(!(q>=0&&q<r))return A.a(s,q)
p=s[q]
o=p.b
n=p.c
if(n===a)n=p.d
if(o!==-1){if(!(o>=0&&o<r))return A.a(s,o)
m=s[o]
if(m.c===q)m.c=n
else m.d=n
if(!(n>=0&&n<r))return A.a(s,n)
s[n].b=o
l.aO(q)
l.aT(o)}else{l.c=n
if(!(n>=0&&n<r))return A.a(s,n)
s[n].b=-1
l.aO(q)}},
aT(a){var s,r,q,p,o,n
for(s=this.a;a!==-1;){a=this.bD(a)
r=s.length
if(!(a>=0&&a<r))return A.a(s,a)
q=s[a]
p=q.c
if(!(p>=0&&p<r))return A.a(s,p)
o=s[p]
p=q.d
if(!(p>=0&&p<r))return A.a(s,p)
n=s[p]
q.sa3(0,1+Math.max(o.e,n.e))
q.a=o.a.a1(n.a)
a=q.b}},
bD(a){var s,r,q,p,o,n=this.a,m=n.length
if(!(a>=0&&a<m))return A.a(n,a)
s=n[a]
r=s.c
if(r===-1||s.e<2)return a
q=s.d
if(!(r>=0&&r<m))return A.a(n,r)
p=n[r]
if(!(q>=0&&q<m))return A.a(n,q)
o=n[q].e-p.e
if(o>1)return this.aV(a,q,r,!0)
if(o<-1)return this.aV(a,r,q,!1)
return a},
aV(a,b,c,d){var s,r,q,p,o,n,m,l,k,j,i,h,g,f=this.a,e=f.length
if(!(a>=0&&a<e))return A.a(f,a)
s=f[a]
if(!(b>=0&&b<e))return A.a(f,b)
r=f[b]
q=r.c
p=r.d
if(!(q>=0&&q<e))return A.a(f,q)
o=f[q]
if(!(p>=0&&p<e))return A.a(f,p)
n=f[p]
r.c=a
r.b=s.b
s.b=b
m=r.b
if(m!==-1){if(!(m>=0&&m<e))return A.a(f,m)
l=f[m]
if(l.c===a)l.c=b
else l.d=b}else this.c=b
if(!(c>=0&&c<e))return A.a(f,c)
k=f[c]
j=o.e>n.e
i=j?q:p
h=j?p:q
r.d=i
if(d)s.d=h
else s.c=h
if(!(h<e))return A.a(f,h)
m=f[h]
m.b=a
g=k.a.a1(m.a)
s.a=g
if(!(i<e))return A.a(f,i)
r.a=g.a1(f[i].a)
s.sa3(0,1+Math.max(k.e,m.e))
m=s.e
if(!(i<f.length))return A.a(f,i)
r.sa3(0,1+Math.max(m,f[i].e))
return b},
bj(a,b){var s,r,q,p,o
t.fT.a(b)
s=this.c
if(s===-1)return
r=A.j([s],t.t)
for(s=this.a;q=r.length,q!==0;){if(0>=q)return A.a(r,-1)
p=r.pop()
if(!(p>=0&&p<s.length))return A.a(s,p)
o=s[p]
if(!o.a.bh(a))continue
q=o.c
if(q===-1){if(!b.$1(p))return}else{B.b.k(r,q)
B.b.k(r,o.d)}}}}
A.d4.prototype={
$1(a){var s,r,q,p=this.a.a
if(!(a>=0&&a<p.length))return A.a(p,a)
s=p[a]
p=s.a
r=this.b.a1(p)
q=this.c
return s.c===-1?r.gaw()+q:r.gaw()-p.gaw()+q},
$S:18}
A.bx.prototype={
aN(){return"ManifoldType."+this.b}}
A.aW.prototype={}
A.ad.prototype={}
A.b5.prototype={}
A.b6.prototype={}
A.b.prototype={
j(a,b){return new A.b(this.a+b.a,this.b+b.b)},
m(a,b){return new A.b(this.a-b.a,this.b-b.b)},
t(a,b){return new A.b(this.a*b,this.b*b)},
G(a){return this.a*a.a+this.b*a.b},
D(a){return this.a*a.b-this.b*a.a},
b4(a){return new A.b(a*this.b,-a*this.a)},
gq(a){var s=this.a,r=this.b
return Math.sqrt(s*s+r*r)},
gY(){var s=this.a,r=this.b
return s*s+r*r},
gZ(){var s=this.gq(0)
if(s<1e-300)return B.c
return new A.b(this.a/s,this.b/s)},
X(a){var s=this.a-a.a,r=this.b-a.b
return s*s+r*r},
h(a){return"("+B.h.aC(this.a,4)+", "+B.h.aC(this.b,4)+")"}}
A.D.prototype={
l(a){var s=this.b,r=a.a,q=this.a,p=a.b
return new A.b(s*r-q*p,q*r+s*p)},
R(a){var s=this.b,r=a.a,q=this.a,p=a.b
return new A.b(s*r+q*p,-q*r+s*p)}}
A.aE.prototype={}
A.ar.prototype={
aE(a){var s,r,q=this,p=q.a,o=q.d,n=q.b,m=q.c,l=p*o-n*m
if(l!==0)l=1/l
s=a.a
r=a.b
return new A.b(l*(o*s-n*r),l*(p*r-m*s))},
gbc(){var s,r=this,q=r.a,p=r.d,o=r.b,n=r.c,m=q*p-o*n
if(m!==0)m=1/m
s=-m
return new A.ar(m*p,s*o,s*n,m*q)},
be(a){var s=this,r=a.a,q=a.b
return new A.b(s.a*r+s.b*q,s.c*r+s.d*q)}}
A.a7.prototype={
bh(a){var s=this
return!(a.a>s.c||a.b>s.d||s.a>a.c||s.b>a.d)},
b3(a,b){var s=this
return s.a<=b.a&&s.b<=b.b&&b.c<=s.c&&b.d<=s.d},
a1(a){var s=this
return new A.a7(Math.min(s.a,a.a),Math.min(s.b,a.b),Math.max(s.c,a.c),Math.max(s.d,a.d))},
gaw(){var s=this
return 2*(s.c-s.a+(s.d-s.b))},
au(a){var s=this
return new A.a7(s.a-a,s.b-a,s.c+a,s.d+a)}}
A.cw.prototype={}
A.bH.prototype={}
A.C.prototype={
b2(a){var s=this.a,r=a*3.141592653589793*s*s
return new A.cw(r,B.c,r*(0.5*s*s+B.c.gY()))},
ap(a){var s=a.b.l(B.c).j(0,a.a),r=s.a,q=this.a,p=s.b
return new A.a7(r-q,p-q,r+q,p+q)},
bo(a,b){var s=this.a
return a.b.l(B.c).j(0,a.a).X(b)<=s*s},
gV(){return this.a}}
A.a_.prototype={
b2(a){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c=this.a,b=c.length
if(0>=b)return A.a(c,0)
s=c[0]
for(--b,r=s.a,q=s.b,p=0,o=0,n=B.c,m=1;m<b;){l=c[m]
k=l.a-r
l=l.b-q;++m
j=c[m]
i=j.a-r
j=j.b-q
h=k*j-l*i
g=0.5*h
p+=g
f=g/3
n=new A.b(n.a+(k+i)*f,n.b+(l+j)*f)
o+=0.08333333333333333*h*(k*k+i*k+i*i+(l*l+j*l+j*j))}e=a*p
n=n.t(0,1/p)
d=s.j(0,n)
return new A.cw(e,d,a*o+e*(d.gY()-n.gY()))},
ap(a){var s,r,q,p,o,n,m,l,k,j,i,h=this.a,g=h.length
if(0>=g)return A.a(h,0)
s=a.b
r=a.a
q=s.l(h[0]).j(0,r)
p=q.a
o=q.b
for(n=r.a,r=r.b,m=o,l=p,k=1;k<g;++k){j=s.l(h[k])
i=j.a+n
j=j.b+r
p=Math.min(p,i)
o=Math.min(o,j)
l=Math.max(l,i)
m=Math.max(m,j)}h=this.d
return new A.a7(p-h,o-h,l+h,m+h)},
bo(a,b){var s,r,q,p,o,n,m,l,k,j=a.b.R(b.m(0,a.a))
for(s=this.a,r=s.length,q=this.b,p=q.length,o=j.a,n=j.b,m=0;m<r;++m){if(!(m<p))return A.a(q,m)
l=q[m]
k=s[m]
if(l.a*(o-k.a)+l.b*(n-k.b)>0)return!1}return!0},
gV(){return this.d}}
A.de.prototype={
$1(a){return this.a.l(t.a.a(a)).j(0,this.b)},
$S:19}
A.e6.prototype={
$1(a){return t.a.a(a).X(this.a)>0.00000625},
$S:20}
A.e7.prototype={
$2(a,b){var s,r=t.a
r.a(a)
r.a(b)
r=a.a
s=b.a
return r!==s?B.h.b1(r,s):B.h.b1(a.b,b.b)},
$S:21}
A.e8.prototype={
$3(a,b,c){return b.m(0,a).D(c.m(0,a))},
$S:22}
A.cX.prototype={}
A.aG.prototype={}
A.dE.prototype={
gck(){return B.b.b6(this.a,0,new A.dF(),t.S)},
cc(){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,b0,b1,b2,b3,b4,b5,b6,b7,b8,b9,c0,c1,c2,c3,c4
for(s=this.a,r=s.length,q=0;q<s.length;s.length===r||(0,A.w)(s),++q){p=s[q]
o=p.a
n=p.b
m=p.c
l=n.as
l===$&&A.k()
k=m.as
k===$&&A.k()
j=n.ax
j===$&&A.k()
i=m.ax
i===$&&A.k()
h=o.a
g=o.b
f=A.fF(o.c,h.db,h.d.gV(),g.db,g.d.gV())
g=p.e=f.a
h=g.b
g=g.a
e=-1*g
for(l+=k,k=f.b,d=p.d,c=-o.e,b=0;a=p.w,b<a;++b){a=o.c.d
if(!(b<a.length))return A.a(a,b)
a0=a[b]
if(!(b<d.length))return A.a(d,b)
a1=d[b]
a=a0.c
a1.c=a
a=a0.d
a1.d=a
if(!(b<k.length))return A.a(k,b)
a=k[b]
a2=n.ch
a3=a.a
a4=a3-a2.a
a=a.b
a2=a-a2.b
a1.a=new A.b(a4,a2)
a5=m.ch
a3-=a5.a
a5=a-a5.b
a1.b=new A.b(a3,a5)
a6=a4*h-a2*g
a7=a3*h-a5*g
a8=l+j*a6*a6+i*a7*a7
a1.e=a8>0?1/a8:0
a9=a4*e-a2*h
b0=a3*e-a5*h
b1=l+j*a9*a9+i*b0*b0
a1.f=b1>0?1/b1:0
a1.r=0
a=m.cx
b2=m.cy
b3=n.cx
b4=n.cy
b5=g*(a.a+-b2*a5-b3.a- -b4*a2)+h*(a.b+b2*a3-b3.b-b4*a4)
if(b5<-1)a1.r=c*b5}if(a===2){k=d.length
if(0>=k)return A.a(d,0)
b6=d[0]
if(1>=k)return A.a(d,1)
b7=d[1]
d=b6.a
b8=d.a*h-d.b*g
d=b6.b
b9=d.a*h-d.b*g
d=b7.a
c0=d.a*h-d.b*g
d=b7.b
c1=d.a*h-d.b*g
g=j*b8
d=i*b9
c2=l+g*b8+d*b9
c3=l+j*c0*c0+i*c1*c1
c4=l+g*c0+d*c1
if(c2*c2<1000*(c2*c3-c4*c4)){l=new A.ar(c2,c4,c4,c3)
p.f=l
p.r=l.gbc()}else p.w=1}}},
cw(){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b
for(s=this.a,r=s.length,q=0;q<s.length;s.length===r||(0,A.w)(s),++q){p=s[q]
o=p.b
n=p.c
m=p.e
l=m.b
k=m.a
j=-1*k
for(i=p.d,h=0;h<p.w;++h){if(!(h<i.length))return A.a(i,h)
g=i[h]
f=g.c
e=g.d
d=k*f+l*e
e=l*f+j*e
f=o.cy
c=o.ax
c===$&&A.k()
b=g.a
o.cy=f-c*(b.a*e-b.b*d)
b=o.cx
c=o.as
c===$&&A.k()
o.cx=new A.b(b.a-d*c,b.b-e*c)
c=n.cy
b=n.ax
b===$&&A.k()
f=g.b
n.cy=c+b*(f.a*e-f.b*d)
f=n.cx
b=n.as
b===$&&A.k()
n.cx=new A.b(f.a+d*b,f.b+e*b)}}},
aK(a,b,c,d,e){var s=a.cx,r=a.as
r===$&&A.k()
a.cx=s.m(0,e.t(0,r))
r=a.cy
s=a.ax
s===$&&A.k()
a.cy=r-s*c.D(e)
s=b.cx
r=b.as
r===$&&A.k()
b.cx=s.j(0,e.t(0,r))
r=b.cy
s=b.ax
s===$&&A.k()
b.cy=r+s*d.D(e)},
bu(){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,b0,b1,b2,b3,b4,b5,b6,b7,b8,b9,c0
for(s=this.a,r=s.length,q=0;q<s.length;s.length===r||(0,A.w)(s),++q){p=s[q]
o=p.b
n=p.c
m=p.e
l=m.b
k=m.a
j=-1*k
i=p.a.d
for(h=p.d,g=0;f=p.w,g<f;++g){if(!(g<h.length))return A.a(h,g)
e=h[g]
f=n.cx
d=n.cy
c=e.b
b=o.cx
a=o.cy
a0=e.a
a1=e.f
a2=i*e.c
a3=e.d
a=a3+-a1*((f.a+-d*c.b-b.a- -a*a0.b)*l+(f.b+d*c.a-b.b-a*a0.a)*j)
a4=-a2
if(!(a<a4))a4=a>a2?a2:a
a5=a4-a3
e.d=a4
this.aK(o,n,a0,c,new A.b(l*a5,j*a5))}if(f===1){for(g=0;g<p.w;++g){if(!(g<h.length))return A.a(h,g)
e=h[g]
j=n.cx
f=n.cy
d=e.b
c=o.cx
b=o.cy
a=e.a
a0=e.e
a1=e.r
a3=e.c
a4=Math.max(a3+-a0*((j.a+-f*d.b-c.a- -b*a.b)*k+(j.b+f*d.a-c.b-b*a.a)*l-a1),0)
a5=a4-a3
e.c=a4
this.aK(o,n,a,d,new A.b(k*a5,l*a5))}continue}j=h.length
if(0>=j)return A.a(h,0)
a6=h[0]
if(1>=j)return A.a(h,1)
a7=h[1]
a8=a6.c
a9=a7.c
h=n.cx
j=n.cy
f=a6.b
d=-j
c=h.a
h=h.b
b=o.cx
a=b.a
b=b.b
a0=o.cy
a1=a6.a
a3=-a0
b0=a7.b
b1=a7.a
b2=a6.r
b3=a7.r
b4=p.f
b5=b4.b
b6=(c+d*f.b-a-a3*a1.b)*k+(h+j*f.a-b-a0*a1.a)*l-b2-(b4.a*a8+b5*a9)
b2=b4.c
b7=(c+d*b0.b-a-a3*b1.b)*k+(h+j*b0.a-b-a0*b1.a)*l-b3-(b2*a8+b4.d*a9)
b3=new A.dG(a8,a9,m,o,a6,a7,n)
b8=p.r.be(new A.b(-b6,-b7))
l=b8.a
if(l>=0&&b8.b>=0){b3.$2(l,b8.b)
continue}b9=-a6.e*b6
if(b9>=0&&b2*b9+b7>=0){b3.$2(b9,0)
continue}c0=-a7.e*b7
if(c0>=0&&b5*c0+b6>=0){b3.$2(0,c0)
continue}if(b6>=0&&b7>=0){b3.$2(0,0)
continue}}},
bw(){var s,r,q,p,o,n,m,l,k,j
for(s=this.a,r=s.length,q=0;q<s.length;s.length===r||(0,A.w)(s),++q){p=s[q]
o=p.a.c.d
for(n=p.d,m=0;m<n.length;++m){l=o.length
if(!(m<l))return A.a(o,m)
k=o[m]
j=n[m]
k.c=j.c
if(!(m<l))return A.a(o,m)
k.d=j.d}}},
bt(){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,b0,b1,b2,b3
for(s=this.a,r=s.length,q=0,p=0;p<s.length;s.length===r||(0,A.w)(s),++p){o=s[p]
n=o.b
m=o.c
l=o.a
k=n.as
k===$&&A.k()
j=n.ax
j===$&&A.k()
i=m.as
i===$&&A.k()
h=m.ax
h===$&&A.k()
for(g=k+i,f=n.d,e=m.d,d=0;d<l.c.d.length;++d){c=n.ch
b=n.CW
a=Math.sin(b)
b=Math.cos(b)
a0=n.ay
a0===$&&A.k()
a0=new A.D(a,b).l(a0)
b=n.CW
a=Math.sin(b)
b=Math.cos(b)
a1=m.ch
a2=m.CW
a3=Math.sin(a2)
a2=Math.cos(a2)
a4=m.ay
a4===$&&A.k()
a4=new A.D(a3,a2).l(a4)
a2=m.CW
a3=Math.sin(a2)
a2=Math.cos(a2)
a5=A.iz(l.c,d,new A.aE(new A.b(c.a-a0.a,c.b-a0.b),new A.D(a,b)),f.gV(),new A.aE(new A.b(a1.a-a4.a,a1.b-a4.b),new A.D(a3,a2)),e.gV())
a6=a5.a
a7=a5.b
a8=a5.c
a2=n.ch
a3=a7.a
a4=a2.a
a1=a3-a4
b=a7.b
a2=a2.b
a=b-a2
a0=m.ch
a3-=a0.a
a0=b-a0.b
if(a8<q)q=a8
c=0.2*(a8+0.005)
if(c<-0.2)a9=-0.2
else a9=c>0?0:c
c=a6.b
b=a6.a
b0=a1*c-a*b
b1=a3*c-a0*b
b2=g+j*b0*b0+h*b1*b1
b3=b2>0?-a9/b2:0
b*=b3
c*=b3
n.ch=new A.b(a4-b*k,a2-c*k)
n.CW=n.CW-j*(a1*c-a*b)
a=m.ch
m.ch=new A.b(a.a+b*i,a.b+c*i)
m.CW=m.CW+h*(a3*c-a0*b)}}return q>=-0.015}}
A.dF.prototype={
$2(a,b){return A.au(a)+t.c1.a(b).w},
$S:23}
A.dG.prototype={
$2(a,b){var s,r,q,p,o,n=this,m=n.c,l=m.t(0,a-n.a),k=m.t(0,b-n.b)
m=n.d
s=m.cx
r=l.j(0,k)
q=m.as
q===$&&A.k()
m.cx=s.m(0,r.t(0,q))
q=m.cy
r=m.ax
r===$&&A.k()
s=n.e
p=n.f
m.cy=q-r*(s.a.D(l)+p.a.D(k))
r=n.r
q=r.cx
m=l.j(0,k)
o=r.as
o===$&&A.k()
r.cx=q.j(0,m.t(0,o))
o=r.cy
m=r.ax
m===$&&A.k()
r.cy=o+m*(s.b.D(l)+p.b.D(k))
s.c=a
p.c=b},
$S:24}
A.az.prototype={}
A.aZ.prototype={
aP(a,b){var s,r,q,p,o,n,m,l,k,j,i,h=this,g=h.a,f=h.b,e=g.CW,d=Math.sin(e)
e=Math.cos(e)
s=g.ay
s===$&&A.k()
h.z=new A.D(d,e).l(h.d.m(0,s))
s=f.CW
e=Math.sin(s)
s=Math.cos(s)
d=f.ay
d===$&&A.k()
d=h.Q=new A.D(e,s).l(h.e.m(0,d))
s=g.as
s===$&&A.k()
e=f.as
e===$&&A.k()
r=g.ax
r===$&&A.k()
q=f.ax
q===$&&A.k()
p=s+e
o=h.z
n=o.b
m=d.b
l=o.a
k=d.a
j=-n*l*r-m*k*q
h.as=new A.ar(p+n*n*r+m*m*q,j,j,p+l*l*r+k*k*q)
p=r+q
h.at=p>0?1/p:0
if(!h.f)h.y=0
i=h.x
g.cx=g.cx.m(0,i.t(0,s))
s=g.cy
o=o.D(i)
p=h.y
g.cy=s-r*(o+p)
f.cx=f.cx.j(0,i.t(0,e))
f.cy=f.cy+q*(d.D(i)+p)},
aY(a){var s,r,q,p,o,n,m,l,k,j,i,h,g=this,f=g.a,e=g.b,d=f.as
d===$&&A.k()
s=e.as
s===$&&A.k()
r=f.ax
r===$&&A.k()
q=e.ax
q===$&&A.k()
if(g.f){p=e.cy
o=f.cy
n=g.at
m=g.y
l=a*g.w
p=m+-n*(p-o-g.r)
n=-l
if(p<n)p=n
else if(p>l)p=l
g.y=p
k=p-m
f.cy=o-r*k
e.cy=e.cy+q*k}p=e.cx
o=e.cy
n=g.Q
o=p.j(0,A.eY(o,n))
p=f.cx
o=o.m(0,p)
j=f.cy
i=g.z
h=o.m(0,A.eY(j,i))
o=g.as.aE(h)
k=new A.b(-o.a,-o.b)
g.x=g.x.j(0,k)
f.cx=p.m(0,k.t(0,d))
f.cy=j-r*i.D(k)
e.cx=e.cx.j(0,k.t(0,s))
e.cy=e.cy+q*n.D(k)},
aX(){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e=this,d=e.a,c=e.b,b=d.CW,a=Math.sin(b)
b=Math.cos(b)
s=d.ay
s===$&&A.k()
r=new A.D(a,b).l(e.d.m(0,s))
s=c.CW
b=Math.sin(s)
s=Math.cos(s)
a=c.ay
a===$&&A.k()
q=new A.D(b,s).l(e.e.m(0,a))
p=c.ch.j(0,q).m(0,d.ch).m(0,r)
o=p.gq(0)
a=d.as
a===$&&A.k()
s=c.as
s===$&&A.k()
b=d.ax
b===$&&A.k()
n=c.ax
n===$&&A.k()
m=a+s
l=r.b
k=q.b
j=r.a
i=q.a
h=n*i
g=-b*j*l-h*k
i=new A.ar(m+b*l*l+n*k*k,g,g,m+b*j*j+h*i).aE(p)
f=new A.b(-i.a,-i.b)
d.ch=d.ch.m(0,f.t(0,a))
d.CW=d.CW-b*r.D(f)
c.ch=c.ch.j(0,f.t(0,s))
c.CW=c.CW+n*q.D(f)
return o<=0.005}}
A.aX.prototype={
aP(a,b){var s,r,q,p,o,n,m,l,k=this,j=k.b,i=j.Q
i===$&&A.k()
s=a*(i*31.41592653589793*31.41592653589793)
i=k.as=a*(2*i*0.7*31.41592653589793+s)
if(i!==0)i=k.as=1/i
r=j.CW
q=Math.sin(r)
r=Math.cos(r)
p=j.ay
p===$&&A.k()
p=k.y=new A.D(q,r).l(k.d.m(0,p))
r=j.as
r===$&&A.k()
q=j.ax
q===$&&A.k()
o=p.b
n=k.as
m=p.a
l=-q*m*o
k.Q=new A.ar(r+q*o*o+n,l,l,r+q*m*m+n).gbc()
k.z=j.ch.j(0,p).m(0,k.e).t(0,s*i)
i=j.cy*=0.98
s=j.cx
o=k.x
j.cx=s.j(0,o.t(0,r))
j.cy=i+q*p.D(o)},
aY(a){var s,r,q=this,p=q.b,o=p.cx.j(0,A.eY(p.cy,q.y)),n=q.Q,m=o.j(0,q.z),l=q.x
m=m.j(0,l.t(0,q.as))
m=q.x=l.j(0,n.be(new A.b(-m.a,-m.b)))
s=a*q.f
r=(m.gY()>s*s?q.x=m.t(0,s/m.gq(0)):m).m(0,l)
n=p.cx
m=p.as
m===$&&A.k()
p.cx=n.j(0,r.t(0,m))
m=p.cy
n=p.ax
n===$&&A.k()
p.cy=m+n*q.y.D(r)},
aX(){return!0}}
A.ch.prototype={
aN(){return"BodyType."+this.b}}
A.av.prototype={}
A.ax.prototype={
cu(){var s,r,q,p,o,n,m,l,k,j,i=this,h=i.c
i.f=0
s=i.a
r=i.b
q=A.jW(s.d,s.db,r.d,r.db)
for(s=q.d,r=s.length,p=h.d,o=0;o<s.length;s.length===r||(0,A.w)(s),++o){n=s[o]
for(m=p.length,l=n.b,k=0;k<m;++k){j=p[k]
if(j.b===l){n.c=j.c
n.d=j.d;++i.f
break}}}i.c=q}}
A.dj.prototype={}
A.b4.prototype={
T(a,b,c,d,e,f,g,h){var s,r,q,p,o,n,m=new A.av(this.f++,g,a,d,f,c,0,0,1,h,e,b,B.c,0,B.ae,B.c,A.j([],t.q))
if(g===B.f){s=a.b2(c)
r=m.Q=s.a
m.as=r>0?1/r:0
q=m.ay=s.b
r=m.at=s.c-r*q.gY()
m.ax=r>0?1/r:0
r=q}else{m.ax=m.at=m.as=m.Q=0
r=m.ay=B.c}p=new A.D(Math.sin(b),Math.cos(b))
q=new A.aE(e,p)
m.db=q
m.ch=p.l(r).j(0,e)
r=this.e
q=a.ap(q)
o=r.aJ()
n=r.a
if(!(o>=0&&o<n.length))return A.a(n,o)
n=n[o]
n.a=q.au(0.1)
n.f=m
n.e=0
n.r=!0
r.aQ(o)
m.fr=o
B.b.k(this.b,m)
return m},
I(a,b,c){return this.T(a,0,1,0.6,b,0,c,null)},
c3(a,b,c,d){return this.T(a,b,c,0.6,d,0,B.f,null)},
c4(a,b,c,d){return this.T(a,0,b,0.6,c,0,B.f,d)},
aq(a,b,c,d){return this.T(a,0,b,c,d,0,B.f,null)},
c0(a,b){return this.T(a,0,1,0.6,b,0,B.f,null)},
c2(a,b,c){return this.T(a,0,1,b,c,0,B.f,null)},
c5(a,b,c,d,e){return this.T(a,b,1,c,d,e,B.f,null)},
c1(a,b,c){return this.T(a,b,1,0.6,c,0,B.f,null)},
a9(a,b){var s,r
A.jV(b,t.dR,"T","addJoint")
b.a(a)
B.b.k(this.c,a)
s=a.a
B.b.k(s.fx,a)
r=a.b
B.b.k(r.fx,a)
this.d.a_(0,A.fG(s,r))
return a},
bS(a,b){var s,r,q,p,o
if(a.c!==B.f&&b.c!==B.f)return!1
for(s=a.fx,r=s.length,q=0;q<r;++q){p=s[q]
o=p.a===b||p.b===b
if(o)return!1}return!0},
bL(){var s,r,q,p,o,n,m,l
for(s=this.b,r=s.length,q=this.e,p=q.a,o=0;n=s.length,o<n;s.length===r||(0,A.w)(s),++o){m=s[o]
l=m.fr
if(!(l>=0&&l<p.length))return A.a(p,l)
n=p[l]
if(!n.r)continue
q.bj(n.a,new A.dw(this,l,m))}for(o=0;o<n;++o){r=s[o].fr
if(!(r>=0&&r<p.length))return A.a(p,r)
p[r].r=!1}},
bE(){var s=A.j([],t.t),r=this.y
r.f=r.e=0
r=this.d
r.a2(0,new A.dv(this,s))
B.b.a2(s,r.gcm(r))},
aF(a,b){var s,r,q=this
q.bL()
q.bE()
q.bU(b,8,3)
s=q.e
r=s.c
if(r===-1)s=0
else{s=s.a
if(!(r>=0&&r<s.length))return A.a(s,r)
r=s[r].e
s=r}q.y.d=s},
bU(a3,a4,a5){var s,r,q,p,o,n,m,l,k,j,i,h,g,f,e,d,c,b,a,a0,a1,a2=this
for(s=a2.b,r=s.length,q=0;q<r;++q){p=s[q]
if(p.c!==B.f)continue
o=p.cx
n=p.y
m=p.dx
l=p.as
l===$&&A.k()
k=p.cy
j=p.ax
j===$&&A.k()
i=p.dy
h=1/(1+a3*p.w)
p.cx=new A.b((o.a+(0*n+m.a*l)*a3)*h,(o.b+(-10*n+m.b*l)*a3)*h)
p.cy=(k+a3*j*i)*(1/(1+a3*p.x))
p.dx=B.c
p.dy=0}r=A.j([],t.eo)
for(o=a2.d,o=new A.ab(o,o.r,o.e,A.N(o).i("ab<2>"));o.A();){n=o.d
if(n.c.d.length>0)r.push(n)}g=A.iy(r,a3,!0,!0)
o=a2.y
o.b=r.length
o.c=g.gck()
g.cc()
g.cw()
for(r=a2.c,o=r.length,q=0;q<r.length;r.length===o||(0,A.w)(r),++q)r[q].aP(a3,!0)
for(f=0;f<a4;++f){for(o=r.length,q=0;q<r.length;r.length===o||(0,A.w)(r),++q)r[q].aY(a3)
g.bu()}g.bw()
for(o=s.length,q=0;q<s.length;s.length===o||(0,A.w)(s),++q){p=s[q]
if(p.c===B.e)continue
e=p.cx
d=p.cy
n=e.a
m=n*a3
l=e.b
k=l*a3
m=m*m+k*k
if(m>4){m=2/Math.sqrt(m)
e=new A.b(n*m,l*m)}c=a3*d
if(c*c>2.4674011002723395)d*=1.5707963267948966/Math.abs(c)
p.cx=e
p.cy=d
n=p.ch
p.ch=new A.b(n.a+e.a*a3,n.b+e.b*a3)
p.CW=p.CW+a3*d}for(f=0;f<a5;++f){b=g.bt()
for(o=r.length,a=!0,q=0;q<r.length;r.length===o||(0,A.w)(r),++q)a=r[q].aX()&&a
if(b&&a)break}for(r=s.length,o=a2.e,q=0;q<s.length;s.length===r||(0,A.w)(s),++q){p=s[q]
if(p.c===B.e)continue
a0=p.db.a
n=p.CW
a1=new A.D(Math.sin(n),Math.cos(n))
n=p.ch
m=p.ay
m===$&&A.k()
m=a1.l(m)
m=new A.aE(new A.b(n.a-m.a,n.b-m.b),a1)
p.db=m
n=p.fr
m=p.d.ap(m)
l=p.db.a
o.ci(n,m,new A.b(l.a-a0.a,l.b-a0.b))}},
cl(a){var s=A.j([],t.e),r=a.a,q=a.b
this.e.bj(new A.a7(r,q,r,q),new A.dx(this,a,s))
return s}}
A.dw.prototype={
$1(a){var s,r,q,p,o
if(a===this.b)return!0
s=this.a
r=s.e.a
if(!(a>=0&&a<r.length))return A.a(r,a)
q=t.R.a(r[a].f)
r=this.c
p=A.fG(r,q)
o=s.d
if(o.S(p))return!0
if(!s.bS(r,q))return!0
s=r.d
o.u(0,p,(A.eZ(s)!==A.eZ(q.d)?s instanceof A.a_:r.b<q.b)?A.fk(r,q):A.fk(q,r))
return!0},
$S:9}
A.dv.prototype={
$2(a,b){var s,r,q,p,o
A.au(a)
t.f.a(b)
s=this.a
r=b.a.fr
q=s.e.a
p=q.length
if(!(r>=0&&r<p))return A.a(q,r)
r=q[r].a
o=b.b.fr
if(!(o>=0&&o<p))return A.a(q,o)
if(!r.bh(q[o].a)){B.b.k(this.b,a)
return}b.cu()
s=s.y
s.e=s.e+b.c.d.length
s.f=s.f+b.f},
$S:25}
A.dx.prototype={
$1(a){var s,r=this.a.e.a
if(!(a>=0&&a<r.length))return A.a(r,a)
s=t.R.a(r[a].f)
if(s.d.bo(s.db,this.b))B.b.k(this.c,s)
return!0},
$S:9}
A.ej.prototype={
$1(a){var s=this.a.value
s.toString
return A.f1(s)},
$S:2}
A.ek.prototype={
$1(a){t.V.a(a)
return A.f1($.es)},
$S:3}
A.el.prototype={
$1(a){var s,r
t.V.a(a)
s=!$.f4
$.f4=s
r=t.h.a(A.h4(a.target))
J.fb(r,s?"play":"pause")},
$S:3}
A.em.prototype={
$1(a){var s=t.u.a(J.hU(a)).checked
s.toString
return $.et=s},
$S:2}
A.en.prototype={
$1(a){var s,r,q=A.hn(t.V.a(a)),p=$.J.p().cl(q),o=A.a5(p),n=o.i("bN<1>"),m=A.eA(new A.bN(p,o.i("U(1)").a(new A.ei()),n),n.i("p.E"))
if(m.length===0){A.ks(q)
return}p=$.J.p()
o=$.e3.p()
n=B.b.gb5(m)
s=B.b.gb5(m).Q
s===$&&A.k()
r=n.db
$.c8=p.a9(new A.aX(r.b.R(q.m(0,r.a)),q,1000*s,B.c,B.c,B.c,B.n,o,n,!1),t.fY)},
$S:3}
A.ei.prototype={
$1(a){return t.R.a(a).c===B.f},
$S:26}
A.eo.prototype={
$1(a){var s
t.V.a(a)
s=$.c8
return s==null?null:s.e=A.hn(a)},
$S:3}
A.eq.prototype={
$1(a){var s,r
if($.c8!=null){s=$.J.p()
r=$.c8
r.toString
B.b.a_(s.c,r)
B.b.a_(r.a.fx,r)
B.b.a_(r.b.fx,r)}$.c8=null},
$S:27}
A.ep.prototype={
$1(a){return A.hw()},
$S:2};(function aliases(){var s=J.br.prototype
s.bx=s.h
s=J.aq.prototype
s.by=s.h})();(function installTearOffs(){var s=hunkHelpers._static_0,r=hunkHelpers._instance_1i,q=hunkHelpers._static_1,p=hunkHelpers._static_2
s(A,"jF","id",5)
r(A.ap.prototype,"gcm","a_","2?(q?)")
q(A,"jS","iv",4)
q(A,"jT","iw",4)
q(A,"jU","ix",4)
s(A,"hk","jN",0)
q(A,"hs","ku",28)
p(A,"kr","km",1)
p(A,"kq","kl",1)
p(A,"ko","kj",1)
p(A,"kn","ki",1)
p(A,"kp","kk",1)})();(function inheritance(){var s=hunkHelpers.mixin,r=hunkHelpers.inherit,q=hunkHelpers.inheritMany
r(A.q,null)
q(A.q,[A.ey,J.br,A.bG,J.bk,A.u,A.G,A.di,A.p,A.ac,A.bO,A.aR,A.aD,A.aj,A.bm,A.am,A.dn,A.db,A.bX,A.by,A.d7,A.aA,A.ab,A.dC,A.a0,A.cS,A.dY,A.dW,A.a8,A.bR,A.W,A.cM,A.bK,A.c4,A.cW,A.bz,A.aP,A.cm,A.e_,A.dH,A.cy,A.bI,A.dJ,A.a9,A.Q,A.cV,A.dk,A.H,A.c2,A.dq,A.cU,A.d2,A.ex,A.cR,A.cO,A.bV,A.bU,A.d3,A.aW,A.ad,A.b5,A.b6,A.b,A.D,A.aE,A.ar,A.a7,A.cw,A.bH,A.cX,A.aG,A.dE,A.az,A.av,A.ax,A.dj,A.b4])
q(J.br,[J.ct,J.bt,J.F,J.aT,J.aU,J.bu,J.aS])
q(J.F,[J.aq,J.t,A.bC,A.v,A.bl,A.cN,A.cn,A.bo,A.c,A.aV])
q(J.aq,[J.cz,J.bL,J.aa])
r(J.cs,A.bG)
r(J.d6,J.t)
q(J.bu,[J.bs,J.cu])
q(A.u,[A.bw,A.af,A.cv,A.cH,A.cD,A.cQ,A.ce,A.a2,A.bM,A.cG,A.bJ,A.cl])
r(A.b0,A.G)
r(A.ck,A.b0)
q(A.p,[A.bp,A.bN])
q(A.bp,[A.V,A.d8,A.d9])
q(A.V,[A.bA,A.bF])
q(A.aj,[A.b8,A.b9])
r(A.bW,A.b8)
r(A.X,A.b9)
r(A.bn,A.bm)
q(A.am,[A.ci,A.cj,A.cF,A.ee,A.eg,A.dz,A.dy,A.dQ,A.dl,A.dV,A.dI,A.d4,A.de,A.e6,A.e8,A.dw,A.dx,A.ej,A.ek,A.el,A.em,A.en,A.ei,A.eo,A.eq,A.ep])
q(A.ci,[A.df,A.dA,A.dB,A.dX,A.dK,A.dM,A.dL,A.dP,A.dO,A.dN,A.dm,A.dU,A.e5,A.e1,A.e0])
r(A.bE,A.af)
q(A.cF,[A.cE,A.aO])
r(A.ap,A.by)
q(A.cj,[A.ef,A.dR,A.da,A.ds,A.dr,A.e7,A.dF,A.dG,A.dv])
r(A.ae,A.bC)
r(A.bS,A.ae)
r(A.bT,A.bS)
r(A.bB,A.bT)
q(A.bB,[A.cx,A.bD])
r(A.ba,A.cQ)
r(A.cT,A.c4)
r(A.c1,A.bz)
r(A.b1,A.c1)
q(A.aP,[A.cg,A.co])
q(A.cm,[A.d1,A.dt])
r(A.cK,A.co)
q(A.a2,[A.aY,A.cr])
r(A.cP,A.c2)
q(A.v,[A.M,A.b3])
q(A.M,[A.B,A.a3])
q(A.B,[A.f,A.e])
q(A.f,[A.cc,A.cd,A.aw,A.cp,A.bq,A.aC])
r(A.aQ,A.cN)
q(A.c,[A.a1,A.cL])
r(A.P,A.a1)
r(A.bP,A.bo)
r(A.bQ,A.bK)
r(A.ah,A.bQ)
q(A.dH,[A.bx,A.ch])
q(A.bH,[A.C,A.a_])
q(A.az,[A.aZ,A.aX])
s(A.b0,A.aD)
s(A.bS,A.G)
s(A.bT,A.aR)
s(A.c1,A.cW)
s(A.cN,A.d2)})()
var v={G:typeof self!="undefined"?self:globalThis,typeUniverse:{eC:new Map(),tR:{},eT:{},tPV:{},sEA:[]},mangledGlobalNames:{i:"int",L:"double",Z:"num",r:"String",U:"bool",Q:"Null",y:"List",q:"Object",O:"Map",n:"JSObject"},mangledNames:{},types:["~()","~(b4,dh)","~(c)","~(P)","~(~())","i()","Q(@)","Q()","@()","U(i)","@(@)","@(@,r)","@(r)","Q(~())","Q(q,b_)","~(q?,q?)","O<r,r>(O<r,r>,r)","0&(r,i?)","L(i)","b(b)","U(b)","i(b,b)","L(b,b,b)","i(i,aG)","~(L,L)","~(i,ax)","U(av)","~(@)","~(Z)"],interceptorsByTag:null,leafTags:null,arrayRti:Symbol("$ti"),rttc:{"2;":(a,b)=>c=>c instanceof A.bW&&a.b(c.a)&&b.b(c.b),"3;":(a,b,c)=>d=>d instanceof A.X&&a.b(d.a)&&b.b(d.b)&&c.b(d.c)}}
A.iQ(v.typeUniverse,JSON.parse('{"cz":"aq","bL":"aq","aa":"aq","kx":"c","kE":"c","kw":"e","kF":"e","kJ":"v","kM":"v","ky":"f","kI":"f","kG":"M","kD":"M","kK":"P","kB":"a1","kz":"a3","kO":"a3","kA":"F","kH":"B","ct":{"U":[],"S":[]},"bt":{"S":[]},"F":{"n":[]},"aq":{"n":[]},"t":{"y":["1"],"n":[],"p":["1"]},"cs":{"bG":[]},"d6":{"t":["1"],"y":["1"],"n":[],"p":["1"]},"bk":{"ao":["1"]},"bu":{"L":[],"Z":[]},"bs":{"L":[],"i":[],"Z":[],"S":[]},"cu":{"L":[],"Z":[],"S":[]},"aS":{"r":[],"fs":[],"S":[]},"bw":{"u":[]},"ck":{"G":["i"],"aD":["i"],"y":["i"],"p":["i"],"G.E":"i","aD.E":"i"},"bp":{"p":["1"]},"V":{"p":["1"]},"ac":{"ao":["1"]},"bA":{"V":["2"],"p":["2"],"p.E":"2","V.E":"2"},"bN":{"p":["1"],"p.E":"1"},"bO":{"ao":["1"]},"b0":{"G":["1"],"aD":["1"],"y":["1"],"p":["1"]},"bF":{"V":["1"],"p":["1"],"p.E":"1","V.E":"1"},"bW":{"b8":[],"aj":[]},"X":{"b9":[],"aj":[]},"bm":{"O":["1","2"]},"bn":{"bm":["1","2"],"O":["1","2"]},"bE":{"af":[],"u":[]},"cv":{"u":[]},"cH":{"u":[]},"bX":{"b_":[]},"am":{"ay":[]},"ci":{"ay":[]},"cj":{"ay":[]},"cF":{"ay":[]},"cE":{"ay":[]},"aO":{"ay":[]},"cD":{"u":[]},"ap":{"by":["1","2"],"fp":["1","2"],"O":["1","2"]},"d8":{"p":["1"],"p.E":"1"},"aA":{"ao":["1"]},"d9":{"p":["1"],"p.E":"1"},"ab":{"ao":["1"]},"b8":{"aj":[]},"b9":{"aj":[]},"bC":{"n":[]},"ae":{"bv":["1"],"n":[]},"bB":{"G":["i"],"ae":["i"],"y":["i"],"bv":["i"],"n":[],"p":["i"],"aR":["i"]},"cx":{"G":["i"],"ae":["i"],"y":["i"],"bv":["i"],"n":[],"p":["i"],"aR":["i"],"S":[],"G.E":"i"},"bD":{"eJ":[],"G":["i"],"ae":["i"],"y":["i"],"bv":["i"],"n":[],"p":["i"],"aR":["i"],"S":[],"G.E":"i"},"cQ":{"u":[]},"ba":{"af":[],"u":[]},"a8":{"u":[]},"W":{"cq":["1"]},"c4":{"fH":[]},"cT":{"c4":[],"fH":[]},"G":{"y":["1"],"p":["1"]},"by":{"O":["1","2"]},"bz":{"O":["1","2"]},"b1":{"c1":["1","2"],"bz":["1","2"],"cW":["1","2"],"O":["1","2"]},"cg":{"aP":["y<i>","r"]},"co":{"aP":["r","y<i>"]},"cK":{"aP":["r","y<i>"]},"L":{"Z":[]},"i":{"Z":[]},"y":{"p":["1"]},"r":{"fs":[]},"ce":{"u":[]},"af":{"u":[]},"a2":{"u":[]},"aY":{"u":[]},"cr":{"u":[]},"bM":{"u":[]},"cG":{"u":[]},"bJ":{"u":[]},"cl":{"u":[]},"cy":{"u":[]},"bI":{"u":[]},"cV":{"b_":[]},"H":{"im":[]},"c2":{"cI":[]},"cU":{"cI":[]},"cP":{"cI":[]},"c":{"n":[]},"P":{"c":[],"n":[]},"f":{"B":[],"v":[],"n":[]},"cc":{"B":[],"v":[],"n":[]},"cd":{"B":[],"v":[],"n":[]},"aw":{"B":[],"v":[],"n":[]},"bl":{"n":[]},"a3":{"v":[],"n":[]},"aQ":{"n":[]},"cn":{"n":[]},"bo":{"eF":["Z"],"n":[]},"B":{"v":[],"n":[]},"v":{"n":[]},"cp":{"B":[],"v":[],"n":[]},"bq":{"fi":[],"B":[],"v":[],"n":[]},"aV":{"n":[]},"M":{"v":[],"n":[]},"aC":{"B":[],"v":[],"n":[]},"a1":{"c":[],"n":[]},"b3":{"du":[],"v":[],"n":[]},"bP":{"eF":["Z"],"n":[]},"bQ":{"bK":["1"]},"ah":{"bQ":["1"],"bK":["1"]},"cO":{"du":[],"v":[],"n":[]},"cL":{"c":[],"n":[]},"bV":{"dh":[]},"e":{"B":[],"v":[],"n":[]},"C":{"bH":[]},"a_":{"bH":[]},"aZ":{"az":[]},"aX":{"az":[]},"i4":{"y":["i"],"p":["i"]},"eJ":{"y":["i"],"p":["i"]}}'))
A.iP(v.typeUniverse,JSON.parse('{"bp":1,"b0":1,"ae":1,"cm":2}'))
var u={f:"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\u03f6\x00\u0404\u03f4 \u03f4\u03f6\u01f6\u01f6\u03f6\u03fc\u01f4\u03ff\u03ff\u0584\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u05d4\u01f4\x00\u01f4\x00\u0504\u05c4\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u0400\x00\u0400\u0200\u03f7\u0200\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u03ff\u0200\u0200\u0200\u03f7\x00",c:"Error handler must accept one Object or one Object and a StackTrace as arguments, and return a value of the returned future's type"}
var t=(function rtii(){var s=A.cZ
return{n:s("a8"),R:s("av"),D:s("aw"),u:s("fi"),O:s("C"),f:s("ax"),h:s("B"),U:s("u"),z:s("c"),Z:s("ay"),hf:s("p<@>"),hb:s("p<i>"),e:s("t<av>"),eo:s("t<ax>"),q:s("t<az>"),k:s("t<aW>"),G:s("t<q>"),s:s("t<r>"),j:s("t<b>"),W:s("t<b6>"),cm:s("t<bU>"),dU:s("t<aG>"),en:s("t<cX>"),w:s("t<L>"),b:s("t<@>"),t:s("t<i>"),T:s("bt"),m:s("n"),g:s("aa"),aU:s("bv<@>"),dR:s("az"),aH:s("y<@>"),L:s("y<i>"),a_:s("aV"),I:s("O<r,r>"),ad:s("bA<b,b>"),V:s("P"),fY:s("aX"),P:s("Q"),K:s("q"),J:s("a_"),gT:s("kL"),bQ:s("+()"),x:s("eF<@>"),fv:s("bF<b>"),Y:s("aZ"),c:s("aC"),l:s("b_"),N:s("r"),dm:s("S"),eK:s("af"),ak:s("bL"),d:s("b1<r,r>"),p:s("cI"),a:s("b"),fe:s("b(b)"),ci:s("du"),E:s("ah<c>"),C:s("ah<P>"),_:s("W<@>"),fJ:s("W<i>"),c1:s("aG"),y:s("U"),al:s("U(q)"),fT:s("U(i)"),i:s("L"),A:s("@"),fO:s("@()"),v:s("@(q)"),Q:s("@(q,b_)"),S:s("i"),ch:s("v?"),eH:s("cq<Q>?"),an:s("n?"),X:s("q?"),dk:s("r?"),F:s("bR<@,@>?"),fQ:s("U?"),cD:s("L?"),B:s("@(c)?"),h6:s("i?"),cg:s("Z?"),g5:s("~()?"),fi:s("~(c)?"),H:s("Z"),o:s("~"),M:s("~()"),r:s("~(Z)")}})();(function constants(){var s=hunkHelpers.makeConstList
B.v=A.aw.prototype
B.k=A.bl.prototype
B.K=A.bq.prototype
B.L=J.br.prototype
B.b=J.t.prototype
B.d=J.bs.prototype
B.h=J.bu.prototype
B.a=J.aS.prototype
B.M=J.aa.prototype
B.N=J.F.prototype
B.x=A.bD.prototype
B.y=J.cz.prototype
B.Z=A.aC.prototype
B.p=J.bL.prototype
B.A=A.b3.prototype
B.q=new A.a7(0,0,0,0)
B.e=new A.ch(0,"static")
B.f=new A.ch(2,"dynamic")
B.af=new A.d1()
B.B=new A.cg()
B.r=function getTagFallback(o) {
  var s = Object.prototype.toString.call(o);
  return s.substring(8, s.length - 1);
}
B.C=function() {
  var toStringFunction = Object.prototype.toString;
  function getTag(o) {
    var s = toStringFunction.call(o);
    return s.substring(8, s.length - 1);
  }
  function getUnknownTag(object, tag) {
    if (/^HTML[A-Z].*Element$/.test(tag)) {
      var name = toStringFunction.call(object);
      if (name == "[object Object]") return null;
      return "HTMLElement";
    }
  }
  function getUnknownTagGenericBrowser(object, tag) {
    if (object instanceof HTMLElement) return "HTMLElement";
    return getUnknownTag(object, tag);
  }
  function prototypeForTag(tag) {
    if (typeof window == "undefined") return null;
    if (typeof window[tag] == "undefined") return null;
    var constructor = window[tag];
    if (typeof constructor != "function") return null;
    return constructor.prototype;
  }
  function discriminator(tag) { return null; }
  var isBrowser = typeof HTMLElement == "function";
  return {
    getTag: getTag,
    getUnknownTag: isBrowser ? getUnknownTagGenericBrowser : getUnknownTag,
    prototypeForTag: prototypeForTag,
    discriminator: discriminator };
}
B.H=function(getTagFallback) {
  return function(hooks) {
    if (typeof navigator != "object") return hooks;
    var userAgent = navigator.userAgent;
    if (typeof userAgent != "string") return hooks;
    if (userAgent.indexOf("DumpRenderTree") >= 0) return hooks;
    if (userAgent.indexOf("Chrome") >= 0) {
      function confirm(p) {
        return typeof window == "object" && window[p] && window[p].name == p;
      }
      if (confirm("Window") && confirm("HTMLElement")) return hooks;
    }
    hooks.getTag = getTagFallback;
  };
}
B.D=function(hooks) {
  if (typeof dartExperimentalFixupGetTag != "function") return hooks;
  hooks.getTag = dartExperimentalFixupGetTag(hooks.getTag);
}
B.G=function(hooks) {
  if (typeof navigator != "object") return hooks;
  var userAgent = navigator.userAgent;
  if (typeof userAgent != "string") return hooks;
  if (userAgent.indexOf("Firefox") == -1) return hooks;
  var getTag = hooks.getTag;
  var quickMap = {
    "BeforeUnloadEvent": "Event",
    "DataTransfer": "Clipboard",
    "GeoGeolocation": "Geolocation",
    "Location": "!Location",
    "WorkerMessageEvent": "MessageEvent",
    "XMLDocument": "!Document"};
  function getTagFirefox(o) {
    var tag = getTag(o);
    return quickMap[tag] || tag;
  }
  hooks.getTag = getTagFirefox;
}
B.F=function(hooks) {
  if (typeof navigator != "object") return hooks;
  var userAgent = navigator.userAgent;
  if (typeof userAgent != "string") return hooks;
  if (userAgent.indexOf("Trident/") == -1) return hooks;
  var getTag = hooks.getTag;
  var quickMap = {
    "BeforeUnloadEvent": "Event",
    "DataTransfer": "Clipboard",
    "HTMLDDElement": "HTMLElement",
    "HTMLDTElement": "HTMLElement",
    "HTMLPhraseElement": "HTMLElement",
    "Position": "Geoposition"
  };
  function getTagIE(o) {
    var tag = getTag(o);
    var newTag = quickMap[tag];
    if (newTag) return newTag;
    if (tag == "Object") {
      if (window.DataView && (o instanceof window.DataView)) return "DataView";
    }
    return tag;
  }
  function prototypeForTagIE(tag) {
    var constructor = window[tag];
    if (constructor == null) return null;
    return constructor.prototype;
  }
  hooks.getTag = getTagIE;
  hooks.prototypeForTag = prototypeForTagIE;
}
B.E=function(hooks) {
  var getTag = hooks.getTag;
  var prototypeForTag = hooks.prototypeForTag;
  function getTagFixed(o) {
    var tag = getTag(o);
    if (tag == "Document") {
      if (!!o.xmlVersion) return "!Document";
      return "!HTMLDocument";
    }
    return tag;
  }
  function prototypeForTagFixed(tag) {
    if (tag == "Document") return null;
    return prototypeForTag(tag);
  }
  hooks.getTag = getTagFixed;
  hooks.prototypeForTag = prototypeForTagFixed;
}
B.t=function(hooks) { return hooks; }

B.I=new A.cy()
B.o=new A.di()
B.u=new A.cK()
B.j=new A.cT()
B.J=new A.cV()
B.P=s(["#e4572e","#29335c","#f3a712","#669bbc","#a8c686","#8f5c9c","#2a9d8f"],t.s)
B.w=new A.bx(0,"circles")
B.l=new A.bx(1,"faceA")
B.Q=new A.bx(2,"faceB")
B.c=new A.b(0,0)
B.O=s([],t.k)
B.i=new A.ad(B.w,B.c,B.c,B.O)
B.S={}
B.R=new A.bn(B.S,[],A.cZ("bn<r,r>"))
B.n=new A.ar(0,0,0,0)
B.T=new A.X(22,0,7.5)
B.U=new A.X(22,0,9)
B.V=new A.X(30,0,4)
B.W=new A.X(30,0,4.5)
B.X=new A.X(40,0,3.5)
B.a_=A.f7("i4")
B.a0=A.f7("q")
B.a1=A.f7("eJ")
B.a2=new A.dt(!1)
B.m=new A.b(0,-1)
B.ag=new A.b(0,-10)
B.a3=new A.b(0,-100)
B.a4=new A.b(12,8)
B.z=new A.b(1,0)
B.a5=new A.b(-1.6,-0.3)
B.a6=new A.b(-1.5,0.4)
B.a7=new A.b(1.4,0.3)
B.a8=new A.b(2.5,0)
B.a9=new A.b(-0.2,0.7)
B.aa=new A.b(-12,8)
B.ab=new A.b(-34,2)
B.ac=new A.b(1.6,-0.3)
B.ad=new A.b(-2.5,0)
B.Y=new A.D(0,1)
B.ae=new A.aE(B.c,B.Y)})();(function staticFields(){$.dS=null
$.T=A.j([],t.G)
$.ft=null
$.dg=0
$.eE=A.jF()
$.fg=null
$.ff=null
$.hq=null
$.hi=null
$.hv=null
$.ea=null
$.eh=null
$.f_=null
$.dT=A.j([],A.cZ("t<y<q>?>"))
$.bd=null
$.c6=null
$.c7=null
$.eT=!1
$.A=B.j
$.d0=A.i8(["pyramid",A.kr(),"dominoes",A.kq(),"bridge",A.ko(),"ball pit",A.kn(),"motor car",A.kp()],t.N,A.cZ("~(b4,dh)"))
$.I=A.dD()
$.d=A.dD()
$.J=A.dD()
$.e3=A.dD()
$.c8=null
$.es="pyramid"
$.f4=!1
$.et=!1
$.f6=0
$.a6=20
$.cY=0
$.eW=9})();(function lazyInitializers(){var s=hunkHelpers.lazyFinal
s($,"kC","hz",()=>A.k6("_$dart_dartClosure"))
s($,"l4","hO",()=>A.j([new J.cs()],A.cZ("t<bG>")))
s($,"kP","hA",()=>A.ag(A.dp({
toString:function(){return"$receiver$"}})))
s($,"kQ","hB",()=>A.ag(A.dp({$method$:null,
toString:function(){return"$receiver$"}})))
s($,"kR","hC",()=>A.ag(A.dp(null)))
s($,"kS","hD",()=>A.ag(function(){var $argumentsExpr$="$arguments$"
try{null.$method$($argumentsExpr$)}catch(r){return r.message}}()))
s($,"kV","hG",()=>A.ag(A.dp(void 0)))
s($,"kW","hH",()=>A.ag(function(){var $argumentsExpr$="$arguments$"
try{(void 0).$method$($argumentsExpr$)}catch(r){return r.message}}()))
s($,"kU","hF",()=>A.ag(A.fA(null)))
s($,"kT","hE",()=>A.ag(function(){try{null.$method$}catch(r){return r.message}}()))
s($,"kY","hJ",()=>A.ag(A.fA(void 0)))
s($,"kX","hI",()=>A.ag(function(){try{(void 0).$method$}catch(r){return r.message}}()))
s($,"kZ","f9",()=>A.iu())
s($,"l2","hN",()=>A.ia(4096))
s($,"l0","hL",()=>new A.e1().$0())
s($,"l1","hM",()=>new A.e0().$0())
s($,"l_","hK",()=>new Int8Array(A.jk(A.j([-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-1,-2,-2,-2,-2,-2,62,-2,62,-2,63,52,53,54,55,56,57,58,59,60,61,-2,-2,-2,-1,-2,-2,-2,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,-2,-2,-2,-2,63,-2,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,-2,-2,-2,-2,-2],t.t))))
s($,"l3","eu",()=>A.ht(B.a0))
s($,"kN","f8",()=>{A.ig()
return $.dg})
s($,"l7","hP",()=>A.ii(7))})();(function nativeSupport(){!function(){var s=function(a){var m={}
m[a]=1
return Object.keys(hunkHelpers.convertToFastObject(m))[0]}
v.getIsolateTag=function(a){return s("___dart_"+a+v.isolateTag)}
var r="___dart_isolate_tags_"
var q=Object[r]||(Object[r]=Object.create(null))
var p="_ZxYxX"
for(var o=0;;o++){var n=s(p+"_"+o+"_")
if(!(n in q)){q[n]=1
v.isolateTag=n
break}}v.dispatchPropertyName=v.getIsolateTag("dispatch_record")}()
hunkHelpers.setOrUpdateInterceptorsByTag({CanvasGradient:J.F,DOMError:J.F,MediaError:J.F,Navigator:J.F,NavigatorConcurrentHardware:J.F,NavigatorUserMediaError:J.F,OverconstrainedError:J.F,PositionError:J.F,GeolocationPositionError:J.F,ArrayBufferView:A.bC,Int8Array:A.cx,Uint8Array:A.bD,HTMLAudioElement:A.f,HTMLBRElement:A.f,HTMLBaseElement:A.f,HTMLBodyElement:A.f,HTMLButtonElement:A.f,HTMLContentElement:A.f,HTMLDListElement:A.f,HTMLDataElement:A.f,HTMLDataListElement:A.f,HTMLDetailsElement:A.f,HTMLDialogElement:A.f,HTMLDivElement:A.f,HTMLEmbedElement:A.f,HTMLFieldSetElement:A.f,HTMLHRElement:A.f,HTMLHeadElement:A.f,HTMLHeadingElement:A.f,HTMLHtmlElement:A.f,HTMLIFrameElement:A.f,HTMLImageElement:A.f,HTMLLIElement:A.f,HTMLLabelElement:A.f,HTMLLegendElement:A.f,HTMLLinkElement:A.f,HTMLMapElement:A.f,HTMLMediaElement:A.f,HTMLMenuElement:A.f,HTMLMetaElement:A.f,HTMLMeterElement:A.f,HTMLModElement:A.f,HTMLOListElement:A.f,HTMLObjectElement:A.f,HTMLOptGroupElement:A.f,HTMLOptionElement:A.f,HTMLOutputElement:A.f,HTMLParagraphElement:A.f,HTMLParamElement:A.f,HTMLPictureElement:A.f,HTMLPreElement:A.f,HTMLProgressElement:A.f,HTMLQuoteElement:A.f,HTMLScriptElement:A.f,HTMLShadowElement:A.f,HTMLSlotElement:A.f,HTMLSourceElement:A.f,HTMLSpanElement:A.f,HTMLStyleElement:A.f,HTMLTableCaptionElement:A.f,HTMLTableCellElement:A.f,HTMLTableDataCellElement:A.f,HTMLTableHeaderCellElement:A.f,HTMLTableColElement:A.f,HTMLTableElement:A.f,HTMLTableRowElement:A.f,HTMLTableSectionElement:A.f,HTMLTemplateElement:A.f,HTMLTextAreaElement:A.f,HTMLTimeElement:A.f,HTMLTitleElement:A.f,HTMLTrackElement:A.f,HTMLUListElement:A.f,HTMLUnknownElement:A.f,HTMLVideoElement:A.f,HTMLDirectoryElement:A.f,HTMLFontElement:A.f,HTMLFrameElement:A.f,HTMLFrameSetElement:A.f,HTMLMarqueeElement:A.f,HTMLElement:A.f,HTMLAnchorElement:A.cc,HTMLAreaElement:A.cd,HTMLCanvasElement:A.aw,CanvasRenderingContext2D:A.bl,CDATASection:A.a3,CharacterData:A.a3,Comment:A.a3,ProcessingInstruction:A.a3,Text:A.a3,CSSStyleDeclaration:A.aQ,MSStyleCSSProperties:A.aQ,CSS2Properties:A.aQ,DOMException:A.cn,DOMRectReadOnly:A.bo,MathMLElement:A.B,Element:A.B,AbortPaymentEvent:A.c,AnimationEvent:A.c,AnimationPlaybackEvent:A.c,ApplicationCacheErrorEvent:A.c,BackgroundFetchClickEvent:A.c,BackgroundFetchEvent:A.c,BackgroundFetchFailEvent:A.c,BackgroundFetchedEvent:A.c,BeforeInstallPromptEvent:A.c,BeforeUnloadEvent:A.c,BlobEvent:A.c,CanMakePaymentEvent:A.c,ClipboardEvent:A.c,CloseEvent:A.c,CustomEvent:A.c,DeviceMotionEvent:A.c,DeviceOrientationEvent:A.c,ErrorEvent:A.c,ExtendableEvent:A.c,ExtendableMessageEvent:A.c,FetchEvent:A.c,FontFaceSetLoadEvent:A.c,ForeignFetchEvent:A.c,GamepadEvent:A.c,HashChangeEvent:A.c,InstallEvent:A.c,MediaEncryptedEvent:A.c,MediaKeyMessageEvent:A.c,MediaQueryListEvent:A.c,MediaStreamEvent:A.c,MediaStreamTrackEvent:A.c,MessageEvent:A.c,MIDIConnectionEvent:A.c,MIDIMessageEvent:A.c,MutationEvent:A.c,NotificationEvent:A.c,PageTransitionEvent:A.c,PaymentRequestEvent:A.c,PaymentRequestUpdateEvent:A.c,PopStateEvent:A.c,PresentationConnectionAvailableEvent:A.c,PresentationConnectionCloseEvent:A.c,ProgressEvent:A.c,PromiseRejectionEvent:A.c,PushEvent:A.c,RTCDataChannelEvent:A.c,RTCDTMFToneChangeEvent:A.c,RTCPeerConnectionIceEvent:A.c,RTCTrackEvent:A.c,SecurityPolicyViolationEvent:A.c,SensorErrorEvent:A.c,SpeechRecognitionError:A.c,SpeechRecognitionEvent:A.c,SpeechSynthesisEvent:A.c,StorageEvent:A.c,SyncEvent:A.c,TrackEvent:A.c,TransitionEvent:A.c,WebKitTransitionEvent:A.c,VRDeviceEvent:A.c,VRDisplayEvent:A.c,VRSessionEvent:A.c,MojoInterfaceRequestEvent:A.c,ResourceProgressEvent:A.c,USBConnectionEvent:A.c,AudioProcessingEvent:A.c,OfflineAudioCompletionEvent:A.c,WebGLContextEvent:A.c,Event:A.c,InputEvent:A.c,SubmitEvent:A.c,IDBOpenDBRequest:A.v,IDBVersionChangeRequest:A.v,IDBRequest:A.v,EventTarget:A.v,HTMLFormElement:A.cp,HTMLInputElement:A.bq,Location:A.aV,MouseEvent:A.P,DragEvent:A.P,PointerEvent:A.P,WheelEvent:A.P,Document:A.M,DocumentFragment:A.M,HTMLDocument:A.M,ShadowRoot:A.M,XMLDocument:A.M,Attr:A.M,DocumentType:A.M,Node:A.M,HTMLSelectElement:A.aC,CompositionEvent:A.a1,FocusEvent:A.a1,KeyboardEvent:A.a1,TextEvent:A.a1,TouchEvent:A.a1,UIEvent:A.a1,Window:A.b3,DOMWindow:A.b3,ClientRect:A.bP,DOMRect:A.bP,IDBVersionChangeEvent:A.cL,SVGAElement:A.e,SVGAnimateElement:A.e,SVGAnimateMotionElement:A.e,SVGAnimateTransformElement:A.e,SVGAnimationElement:A.e,SVGCircleElement:A.e,SVGClipPathElement:A.e,SVGDefsElement:A.e,SVGDescElement:A.e,SVGDiscardElement:A.e,SVGEllipseElement:A.e,SVGFEBlendElement:A.e,SVGFEColorMatrixElement:A.e,SVGFEComponentTransferElement:A.e,SVGFECompositeElement:A.e,SVGFEConvolveMatrixElement:A.e,SVGFEDiffuseLightingElement:A.e,SVGFEDisplacementMapElement:A.e,SVGFEDistantLightElement:A.e,SVGFEFloodElement:A.e,SVGFEFuncAElement:A.e,SVGFEFuncBElement:A.e,SVGFEFuncGElement:A.e,SVGFEFuncRElement:A.e,SVGFEGaussianBlurElement:A.e,SVGFEImageElement:A.e,SVGFEMergeElement:A.e,SVGFEMergeNodeElement:A.e,SVGFEMorphologyElement:A.e,SVGFEOffsetElement:A.e,SVGFEPointLightElement:A.e,SVGFESpecularLightingElement:A.e,SVGFESpotLightElement:A.e,SVGFETileElement:A.e,SVGFETurbulenceElement:A.e,SVGFilterElement:A.e,SVGForeignObjectElement:A.e,SVGGElement:A.e,SVGGeometryElement:A.e,SVGGraphicsElement:A.e,SVGImageElement:A.e,SVGLineElement:A.e,SVGLinearGradientElement:A.e,SVGMarkerElement:A.e,SVGMaskElement:A.e,SVGMetadataElement:A.e,SVGPathElement:A.e,SVGPatternElement:A.e,SVGPolygonElement:A.e,SVGPolylineElement:A.e,SVGRadialGradientElement:A.e,SVGRectElement:A.e,SVGScriptElement:A.e,SVGSetElement:A.e,SVGStopElement:A.e,SVGStyleElement:A.e,SVGElement:A.e,SVGSVGElement:A.e,SVGSwitchElement:A.e,SVGSymbolElement:A.e,SVGTSpanElement:A.e,SVGTextContentElement:A.e,SVGTextElement:A.e,SVGTextPathElement:A.e,SVGTextPositioningElement:A.e,SVGTitleElement:A.e,SVGUseElement:A.e,SVGViewElement:A.e,SVGGradientElement:A.e,SVGComponentTransferFunctionElement:A.e,SVGFEDropShadowElement:A.e,SVGMPathElement:A.e})
hunkHelpers.setOrUpdateLeafTags({CanvasGradient:true,DOMError:true,MediaError:true,Navigator:true,NavigatorConcurrentHardware:true,NavigatorUserMediaError:true,OverconstrainedError:true,PositionError:true,GeolocationPositionError:true,ArrayBufferView:false,Int8Array:true,Uint8Array:false,HTMLAudioElement:true,HTMLBRElement:true,HTMLBaseElement:true,HTMLBodyElement:true,HTMLButtonElement:true,HTMLContentElement:true,HTMLDListElement:true,HTMLDataElement:true,HTMLDataListElement:true,HTMLDetailsElement:true,HTMLDialogElement:true,HTMLDivElement:true,HTMLEmbedElement:true,HTMLFieldSetElement:true,HTMLHRElement:true,HTMLHeadElement:true,HTMLHeadingElement:true,HTMLHtmlElement:true,HTMLIFrameElement:true,HTMLImageElement:true,HTMLLIElement:true,HTMLLabelElement:true,HTMLLegendElement:true,HTMLLinkElement:true,HTMLMapElement:true,HTMLMediaElement:true,HTMLMenuElement:true,HTMLMetaElement:true,HTMLMeterElement:true,HTMLModElement:true,HTMLOListElement:true,HTMLObjectElement:true,HTMLOptGroupElement:true,HTMLOptionElement:true,HTMLOutputElement:true,HTMLParagraphElement:true,HTMLParamElement:true,HTMLPictureElement:true,HTMLPreElement:true,HTMLProgressElement:true,HTMLQuoteElement:true,HTMLScriptElement:true,HTMLShadowElement:true,HTMLSlotElement:true,HTMLSourceElement:true,HTMLSpanElement:true,HTMLStyleElement:true,HTMLTableCaptionElement:true,HTMLTableCellElement:true,HTMLTableDataCellElement:true,HTMLTableHeaderCellElement:true,HTMLTableColElement:true,HTMLTableElement:true,HTMLTableRowElement:true,HTMLTableSectionElement:true,HTMLTemplateElement:true,HTMLTextAreaElement:true,HTMLTimeElement:true,HTMLTitleElement:true,HTMLTrackElement:true,HTMLUListElement:true,HTMLUnknownElement:true,HTMLVideoElement:true,HTMLDirectoryElement:true,HTMLFontElement:true,HTMLFrameElement:true,HTMLFrameSetElement:true,HTMLMarqueeElement:true,HTMLElement:false,HTMLAnchorElement:true,HTMLAreaElement:true,HTMLCanvasElement:true,CanvasRenderingContext2D:true,CDATASection:true,CharacterData:true,Comment:true,ProcessingInstruction:true,Text:true,CSSStyleDeclaration:true,MSStyleCSSProperties:true,CSS2Properties:true,DOMException:true,DOMRectReadOnly:false,MathMLElement:true,Element:false,AbortPaymentEvent:true,AnimationEvent:true,AnimationPlaybackEvent:true,ApplicationCacheErrorEvent:true,BackgroundFetchClickEvent:true,BackgroundFetchEvent:true,BackgroundFetchFailEvent:true,BackgroundFetchedEvent:true,BeforeInstallPromptEvent:true,BeforeUnloadEvent:true,BlobEvent:true,CanMakePaymentEvent:true,ClipboardEvent:true,CloseEvent:true,CustomEvent:true,DeviceMotionEvent:true,DeviceOrientationEvent:true,ErrorEvent:true,ExtendableEvent:true,ExtendableMessageEvent:true,FetchEvent:true,FontFaceSetLoadEvent:true,ForeignFetchEvent:true,GamepadEvent:true,HashChangeEvent:true,InstallEvent:true,MediaEncryptedEvent:true,MediaKeyMessageEvent:true,MediaQueryListEvent:true,MediaStreamEvent:true,MediaStreamTrackEvent:true,MessageEvent:true,MIDIConnectionEvent:true,MIDIMessageEvent:true,MutationEvent:true,NotificationEvent:true,PageTransitionEvent:true,PaymentRequestEvent:true,PaymentRequestUpdateEvent:true,PopStateEvent:true,PresentationConnectionAvailableEvent:true,PresentationConnectionCloseEvent:true,ProgressEvent:true,PromiseRejectionEvent:true,PushEvent:true,RTCDataChannelEvent:true,RTCDTMFToneChangeEvent:true,RTCPeerConnectionIceEvent:true,RTCTrackEvent:true,SecurityPolicyViolationEvent:true,SensorErrorEvent:true,SpeechRecognitionError:true,SpeechRecognitionEvent:true,SpeechSynthesisEvent:true,StorageEvent:true,SyncEvent:true,TrackEvent:true,TransitionEvent:true,WebKitTransitionEvent:true,VRDeviceEvent:true,VRDisplayEvent:true,VRSessionEvent:true,MojoInterfaceRequestEvent:true,ResourceProgressEvent:true,USBConnectionEvent:true,AudioProcessingEvent:true,OfflineAudioCompletionEvent:true,WebGLContextEvent:true,Event:false,InputEvent:false,SubmitEvent:false,IDBOpenDBRequest:true,IDBVersionChangeRequest:true,IDBRequest:true,EventTarget:false,HTMLFormElement:true,HTMLInputElement:true,Location:true,MouseEvent:true,DragEvent:true,PointerEvent:true,WheelEvent:true,Document:true,DocumentFragment:true,HTMLDocument:true,ShadowRoot:true,XMLDocument:true,Attr:true,DocumentType:true,Node:false,HTMLSelectElement:true,CompositionEvent:true,FocusEvent:true,KeyboardEvent:true,TextEvent:true,TouchEvent:true,UIEvent:false,Window:true,DOMWindow:true,ClientRect:true,DOMRect:true,IDBVersionChangeEvent:true,SVGAElement:true,SVGAnimateElement:true,SVGAnimateMotionElement:true,SVGAnimateTransformElement:true,SVGAnimationElement:true,SVGCircleElement:true,SVGClipPathElement:true,SVGDefsElement:true,SVGDescElement:true,SVGDiscardElement:true,SVGEllipseElement:true,SVGFEBlendElement:true,SVGFEColorMatrixElement:true,SVGFEComponentTransferElement:true,SVGFECompositeElement:true,SVGFEConvolveMatrixElement:true,SVGFEDiffuseLightingElement:true,SVGFEDisplacementMapElement:true,SVGFEDistantLightElement:true,SVGFEFloodElement:true,SVGFEFuncAElement:true,SVGFEFuncBElement:true,SVGFEFuncGElement:true,SVGFEFuncRElement:true,SVGFEGaussianBlurElement:true,SVGFEImageElement:true,SVGFEMergeElement:true,SVGFEMergeNodeElement:true,SVGFEMorphologyElement:true,SVGFEOffsetElement:true,SVGFEPointLightElement:true,SVGFESpecularLightingElement:true,SVGFESpotLightElement:true,SVGFETileElement:true,SVGFETurbulenceElement:true,SVGFilterElement:true,SVGForeignObjectElement:true,SVGGElement:true,SVGGeometryElement:true,SVGGraphicsElement:true,SVGImageElement:true,SVGLineElement:true,SVGLinearGradientElement:true,SVGMarkerElement:true,SVGMaskElement:true,SVGMetadataElement:true,SVGPathElement:true,SVGPatternElement:true,SVGPolygonElement:true,SVGPolylineElement:true,SVGRadialGradientElement:true,SVGRectElement:true,SVGScriptElement:true,SVGSetElement:true,SVGStopElement:true,SVGStyleElement:true,SVGElement:true,SVGSVGElement:true,SVGSwitchElement:true,SVGSymbolElement:true,SVGTSpanElement:true,SVGTextContentElement:true,SVGTextElement:true,SVGTextPathElement:true,SVGTextPositioningElement:true,SVGTitleElement:true,SVGUseElement:true,SVGViewElement:true,SVGGradientElement:true,SVGComponentTransferFunctionElement:true,SVGFEDropShadowElement:true,SVGMPathElement:true})
A.ae.$nativeSuperclassTag="ArrayBufferView"
A.bS.$nativeSuperclassTag="ArrayBufferView"
A.bT.$nativeSuperclassTag="ArrayBufferView"
A.bB.$nativeSuperclassTag="ArrayBufferView"})()
Function.prototype.$1=function(a){return this(a)}
Function.prototype.$0=function(){return this()}
Function.prototype.$2=function(a,b){return this(a,b)}
Function.prototype.$3=function(a,b,c){return this(a,b,c)}
Function.prototype.$4=function(a,b,c,d){return this(a,b,c,d)}
convertAllToFastObject(w)
convertToFastObject($);(function(a){if(typeof document==="undefined"){a(null)
return}if(typeof document.currentScript!="undefined"){a(document.currentScript)
return}var s=document.scripts
function onLoad(b){for(var q=0;q<s.length;++q){s[q].removeEventListener("load",onLoad,false)}a(b.target)}for(var r=0;r<s.length;++r){s[r].addEventListener("load",onLoad,false)}})(function(a){v.currentScript=a
var s=A.kf
if(typeof dartMainRunner==="function"){dartMainRunner(s,[])}else{s([])}})})()
//# sourceMappingURL=main.dart.js.map
