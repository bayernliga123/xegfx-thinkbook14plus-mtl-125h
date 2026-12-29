#include <cstdio>
extern "C" void k(const unsigned char*, const unsigned int*, unsigned int*, const unsigned int&);
int main(){ static unsigned char a[256]; static unsigned b[64]; static unsigned o[256] __attribute__((aligned(16)));
 for(unsigned c=0;c<4;c++){ // every run starts with fresh buffers, as on the device
  for(int i=0;i<256;i++)a[i]=i*7+3; for(int i=0;i<64;i++)b[i]=i*1000+17; __builtin_memset(o,0,sizeof o); k(a,b,o,c); for(int i=0;i<8;i++)printf("%u ",o[i]); puts("");} }
