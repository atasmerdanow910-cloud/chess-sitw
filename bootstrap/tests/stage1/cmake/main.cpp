#include <format>
#include <iostream>
#include <ranges>
#include <vector>

int main()
{
    std::vector<int> v{1, 2, 3, 4};
    auto squares = v | std::views::transform([](int x) { return x * x; });
    int sum = 0;
    for (int s : squares)
        sum += s;
    std::cout << std::format("hello from cmake and ninja: {}", sum) << '\n';
}
