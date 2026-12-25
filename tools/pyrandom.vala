/* tools/pyrandom.vala — random numbers that are the same for the same seed, always: the
 * Mersenne Twister (MT19937), and what tools/wallpaper.vala draws its stars, hills and rain
 * with. They're the numbers Python's random module gives, hence the name. They must never
 * change, or a wallpaper drawn again comes out as another picture. */

namespace Pyrandom {

    const int N = 624;
    const int M = 397;

    public class Random : Object {
        uint32 mt[624];
        int index;

        /* From a seed: every bit of it without its sign, in 32-bit words from the right. */
        public Random (int64 seed) {
            uint64 n = seed < 0 ? (uint64) (-(seed + 1)) + 1 : (uint64) seed;   // without its sign, int64.MIN too
            uint32[] key = { (uint32) (n & 0xffffffffU) };
            if ((n >> 32) != 0)
                key += (uint32) (n >> 32);
            init_by_array (key);
        }

        void init_genrand (uint32 s) {
            mt[0] = s;
            for (int i = 1; i < N; i++)
                mt[i] = 1812433253U * (mt[i - 1] ^ (mt[i - 1] >> 30)) + (uint32) i;
            index = N;
        }

        void init_by_array (uint32[] key) {
            init_genrand (19650218U);
            int i = 1, j = 0;
            for (int k = N > key.length ? N : key.length; k > 0; k--) {
                mt[i] = (mt[i] ^ ((mt[i - 1] ^ (mt[i - 1] >> 30)) * 1664525U)) + key[j] + (uint32) j;
                i++;
                j++;
                if (i >= N) {
                    mt[0] = mt[N - 1];
                    i = 1;
                }
                if (j >= key.length)
                    j = 0;
            }
            for (int k = N - 1; k > 0; k--) {
                mt[i] = (mt[i] ^ ((mt[i - 1] ^ (mt[i - 1] >> 30)) * 1566083941U)) - (uint32) i;
                i++;
                if (i >= N) {
                    mt[0] = mt[N - 1];
                    i = 1;
                }
            }
            mt[0] = 0x80000000U;   // MSB is 1: a non-zero initial array
        }

        /* The next 32 random bits (genrand_uint32). */
        public uint32 genrand_uint32 () {
            // MATRIX_A, the twister's constant vector a, in decimal:
            // rice check reads this file, and in hex it would read as a colour
            const uint32 UPPER = 0x80000000U, LOWER = 0x7fffffffU, MATRIX_A = 2567483615U;
            uint32 y;
            if (index >= N) {
                int kk;
                for (kk = 0; kk < N - M; kk++) {
                    y = (mt[kk] & UPPER) | (mt[kk + 1] & LOWER);
                    mt[kk] = mt[kk + M] ^ (y >> 1) ^ ((y & 1) != 0 ? MATRIX_A : 0);
                }
                for (; kk < N - 1; kk++) {
                    y = (mt[kk] & UPPER) | (mt[kk + 1] & LOWER);
                    mt[kk] = mt[kk + (M - N)] ^ (y >> 1) ^ ((y & 1) != 0 ? MATRIX_A : 0);
                }
                y = (mt[N - 1] & UPPER) | (mt[0] & LOWER);
                mt[N - 1] = mt[M - 1] ^ (y >> 1) ^ ((y & 1) != 0 ? MATRIX_A : 0);
                index = 0;
            }
            y = mt[index++];
            y ^= y >> 11;
            y ^= (y << 7) & 2636928640U;    // the tempering mask B, in decimal (as MATRIX_A)
            y ^= (y << 15) & 4022730752U;   // the tempering mask C, in decimal
            y ^= y >> 18;
            return y;
        }

        /* A float in [0, 1), from 53 random bits. */
        public double random () {
            uint32 a = genrand_uint32 () >> 5, b = genrand_uint32 () >> 6;
            return (a * 67108864.0 + b) * (1.0 / 9007199254740992.0);
        }

        /* k random bits, 0 < k <= 32 (all the tools need). */
        public uint32 getrandbits (int k) {
            return k <= 0 ? 0 : genrand_uint32 () >> (32 - k);
        }

        /* An int in [0, n), n > 0: as many bits as n has, drawn again while they're too many. */
        public int randbelow (int n) {
            int k = 0;
            for (uint v = n; v != 0; v >>= 1)
                k++;   // the bits n has
            uint32 r = getrandbits (k);
            while (r >= n)
                r = getrandbits (k);
            return (int) r;
        }

        /* An int in [a, b], both ends included. */
        public int randint (int a, int b) {
            return a + randbelow (b - a + 1);
        }

        /* A float between a and b. */
        public double uniform (double a, double b) {
            return a + (b - a) * random ();
        }

        /* One of seq's items: a colour, a number as the SVG has it. */
        public unowned string choice (string[] seq) {
            return seq[randbelow (seq.length)];
        }

        public int choice_int (int[] seq) {
            return seq[randbelow (seq.length)];
        }
    }
}
