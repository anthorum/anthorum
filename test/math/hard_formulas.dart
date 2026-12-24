/// Formulas as researchers write them: long, nested, aligned over lines, with
/// matrices, cases, indices above and below, operators and text.
const hardFormulas = <String, String>{
  'maxwell': r'''
$
  nabla dot bold(E) &= rho / epsilon_0, quad &
  nabla times bold(E) &= -(partial bold(B)) / (partial t) \
  nabla dot bold(B) &= 0, &
  nabla times bold(B) &= mu_0 bold(J) + mu_0 epsilon_0 (partial bold(E)) / (partial t)
$''',
  'fourier': r'''
$ X_k = sum_(n=0)^(N-1) x_n e^(-i 2 pi k n slash N)
  = underbrace(sum_(m=0)^(N slash 2 - 1) x_(2 m) e^(-(2 pi i) / (N slash 2) m k), "even part")
  + e^(-(2 pi i) / N k) underbrace(sum_(m=0)^(N slash 2 - 1) x_(2 m + 1) e^(-(2 pi i) / (N slash 2) m k), "odd part") $''',
  'einstein': r'''
$ R_(mu nu) - 1/2 R thin g_(mu nu) + Lambda g_(mu nu) = (8 pi G) / c^4 T_(mu nu), quad
  Gamma^lambda_(mu nu) = 1/2 g^(lambda sigma) (partial_mu g_(sigma nu) + partial_nu g_(sigma mu) - partial_sigma g_(mu nu)) $''',
  'matrix': r'''
$ det mat(delim: "[",
    a_(1 1), a_(1 2), dots.c, a_(1 n);
    a_(2 1), a_(2 2), dots.c, a_(2 n);
    dots.v, dots.v, dots.down, dots.v;
    a_(n 1), a_(n 2), dots.c, a_(n n))
  = sum_(sigma in S_n) "sgn"(sigma) product_(i=1)^n a_(i, sigma(i)) $''',
  'cases': r'''
$ f(x) = cases(
    x^2 sin(1/x) &quad "if" x != 0,
    0 &quad "otherwise, so" f'(0) = lim_(h -> 0) f(h)/h = 0,
  ) $ <eq:cases>''',
  'gauss': r'''
$ integral_(-infinity)^infinity e^(-x^2) dif x
  = sqrt(integral_0^(2 pi) integral_0^infinity e^(-r^2) r dif r dif theta)
  = sqrt(pi) $''',
  'bayes': r'''
$
  p(theta | cal(D)) &= (p(cal(D) | theta) p(theta)) / (integral p(cal(D) | theta') p(theta') dif theta') \
  log p(cal(D)) &>= EE_(q(theta)) [log p(cal(D) | theta)] - "KL"(q(theta) || p(theta)) \

  hat(theta) &= arg max_theta sum_(i=1)^n log p(y_i | bold(x)_i, theta) - lambda ||theta||_2^2
$ <eq:elbo>''',
  'attention': r'''
$ "Attention"(Q, K, V) = "softmax"((Q K^top) / sqrt(d_k)) V $''',
  'fraction': r'''
$ phi = 1 + 1 / (1 + 1 / (1 + 1 / (1 + dots.down))), quad
  zeta(s) = product_(p "prime") 1 / (1 - p^(-s)) = sum_(n=1)^infinity 1 / n^s $''',
  'schroedinger': r'''
$ i ℏ partial / (partial t) Psi(bold(r), t)
  = [-ℏ^2 / (2 m) nabla^2 + V(bold(r), t)] Psi(bold(r), t) $''',
  'inline_euler': r'$e^(i pi) + 1 = 0$',
  'inline_deep': r'$hat(beta) = (X^top X)^(-1) X^top bold(y)$',
  'inline_code': r'$"cost" = #calc.pow(2, 3) "€"$',
};
